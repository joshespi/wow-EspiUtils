-- Unit specs for the pure Raw Materials breakdown in MaterialsCore.lua, run with: busted spec/materials_spec.lua
-- The core takes its data as plain tables and functions, so no WoW stubs are needed.

local helpers = require("helpers")

-- Item IDs used throughout.
local TOP, BOLT, THREAD = 100, 10, 20
local PLAYER_PROF = 1

-- opts: recipes (outputItemID -> index entry), top (reagents of recipe 1 as { {id, qty, otherRanks} }),
-- reagents (recipeID -> reagents as { {id, qty, otherRanks} }, for recipes other than 1),
-- owned (itemID -> count), names (itemID -> name), settings (overrides for the materials db),
-- yields (recipeID -> { yield, varies } of a listed recipe), profession (what the open profession reports), recipeName (replaces the recipe name source),
-- closed (true: no profession window is open)
local function Setup(opts)
    local owned = opts.owned or {}
    local names = opts.names or {}
    local function Reagents(list)
        local out = {}
        for _, r in ipairs(list) do out[#out + 1] = { id = r[1], qty = r[2], otherRanks = r[3] } end
        return out
    end
    local byRecipe = {}
    for id, list in pairs(opts.reagents or {}) do byRecipe[id] = Reagents(list) end
    if opts.top then byRecipe[1] = Reagents(opts.top) end

    local settings = { useIntermediates = true, expandOthers = true }
    for k, v in pairs(opts.settings or {}) do settings[k] = v end

    local src = {
        recipes = opts.recipes or {},
        settings = settings,
        profession = not opts.closed and (opts.profession or PLAYER_PROF) or nil,
        reagents = function(id)
            local yield = opts.yields and opts.yields[id] or {}
            return byRecipe[id], yield[1], yield[2]
        end,
        recipeName = opts.recipeName or function(id) return "Recipe " .. id end,
        owned = function(id) return owned[id] or 0 end,
        itemName = function(id) return names[id] or ("item:" .. id) end,
    }
    local addon = {}
    assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
    local core = addon.MaterialsCore
    return {
        MAX_DEPTH = core.MAX_DEPTH,
        -- One recipe: a one-entry craft list.
        Compute = function(recipeID, count)
            return core.ComputeList(src, { { recipeID = recipeID, count = count } })
        end,
        ComputeList = function(entries) return core.ComputeList(src, entries) end,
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
        assert.same({ recipeID = 1, name = "Recipe 1", count = 1, yield = 1 }, result.entries[1])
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

        for _, open in ipairs({ PLAYER_PROF, OTHER, false }) do
            it("uses each listed recipe's own profession with window " .. tostring(open), function()
                local recipes = BoltRecipes()
                recipes[TOP] = Entry(1, 1, { { id = BOLT, qty = 1 } })
                recipes[TOP + 1] = Entry(3, 1, { { id = BOLT, qty = 1 } }, { profession = OTHER })
                local t = Setup({ recipes = recipes, closed = not open, profession = open or nil,
                    settings = { expandOthers = false }, top = { { BOLT, 2 } }, reagents = { [3] = { { BOLT, 7 } } } })
                local result = t.ComputeList({ { recipeID = 1, count = 1 }, { recipeID = 3, count = 1 } })
                assert.equals(3, RowOf(result, THREAD).need) -- recipe 1 crafts its bolts
                assert.equals(7, RowOf(result, BOLT).need)   -- recipe 3 can't
            end)
        end

        it("expands everything for a listed recipe not in the index while no window is open", function()
            local t = BoltSetup({ closed = true, settings = { expandOthers = false } })
            assert.equals(9, RowOf(t.Compute(1, 1), THREAD).need)
        end)

        it("uses the profession saved with a listed recipe that isn't in the index", function()
            for _, open in ipairs({ PLAYER_PROF, OTHER, false }) do
                local t = BoltSetup({ closed = not open, profession = open or nil, settings = { expandOthers = false } })
                local other = t.ComputeList({ { recipeID = 1, count = 1, profession = OTHER } })
                assert.is_nil(RowOf(other, THREAD))
                assert.is_not_nil(RowOf(other, BOLT))
                local own = t.ComputeList({ { recipeID = 1, count = 1, profession = PLAYER_PROF } })
                assert.equals(9, RowOf(own, THREAD).need)
            end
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

    describe("quality ranks", function()
        local BOLT2, BOLT3, THREAD2 = 110, 111, 120

        it("adds the owned items of every rank to a raw row", function()
            local t = Setup({ top = { { BOLT, 5, { BOLT2, BOLT3 } } }, owned = { [BOLT2] = 1, [BOLT3] = 2 } })
            local result = t.Compute(1, 1)
            assert.equals(1, #result.raw)
            assert.same({ id = BOLT, need = 5, have = 3, short = 2, name = "item:10" }, result.raw[1])
        end)

        it("returns the other ranks of each reagent, and none for an item without them", function()
            local t = Setup({ top = { { THREAD, 1, { 23, 22 } }, { THREAD, 1, { 22 } }, { BOLT, 1 } } })
            local result = t.Compute(1, 1)
            assert.same({ [22] = true, [23] = true }, result.ranks[THREAD])
            assert.is_nil(result.ranks[BOLT])
        end)

        it("uses owned intermediates of every rank", function()
            local t = BoltSetup({ top = { { BOLT, 5, { BOLT2 } } }, owned = { [BOLT] = 1, [BOLT2] = 2 } })
            local result = t.Compute(1, 1)
            assert.equals(3, RowOf(result, BOLT).need)
            assert.equals(3, RowOf(result, BOLT).have)
            assert.equals(1, StepOf(result, BOLT).crafts)
            assert.equals(3, RowOf(result, THREAD).need)
        end)

        it("reads the ranks of an indexed recipe's reagents", function()
            local t = BoltSetup({
                recipes = { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3, otherRanks = { THREAD2 } } }) },
                owned = { [THREAD2] = 4 },
            })
            assert.equals(4, RowOf(t.Compute(1, 1), THREAD).have)
        end)

        it("counts them for a reagent shared with a recipe that has none saved", function()
            local t = Setup({
                reagents = { [1] = { { BOLT, 1 } }, [3] = { { BOLT, 1, { BOLT2 } } } },
                owned = { [BOLT2] = 2 },
            })
            local result = t.ComputeList({ { recipeID = 1, count = 1 }, { recipeID = 3, count = 1 } })
            assert.equals(2, RowOf(result, BOLT).have)
        end)

        it("counts an item listed twice once", function()
            local t = Setup({ top = { { BOLT, 5, { BOLT, BOLT2, BOLT2 } } }, owned = { [BOLT] = 1, [BOLT2] = 1 } })
            assert.equals(2, RowOf(t.Compute(1, 1), BOLT).have)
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
        assert.equals("recipe 1", t.Compute(1, 1).entries[1].name)
    end)

    it("flags varies when a used recipe has a variable yield", function()
        local t = Setup({
            recipes = { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }, { varies = true }) },
            top = { { BOLT, 5 } },
        })
        assert.is_true(t.Compute(1, 1).varies)
        assert.is_false(BoltSetup().Compute(1, 1).varies)
    end)

    it("flags varies for a listed recipe only when it is in the breakdown", function()
        local t = Setup({
            reagents = { [2] = { { THREAD, 1 } }, [3] = {} },
            yields = { [2] = { 2, true }, [3] = { 2, true } },
            top = { { BOLT, 5 } },
        })
        local fixed, varying, unreadable = { recipeID = 1, count = 1 }, { recipeID = 2, count = 1 }, { recipeID = 3, count = 1 }
        assert.is_true(t.ComputeList({ fixed, varying }).varies)
        assert.is_false(t.ComputeList({ fixed, unreadable }).varies)
    end)
end)

describe("Materials ComputeList", function()
    -- Recipe 1 needs 5 bolts, recipe 3 needs 1 bolt and 4 dust; bolts are made 2 per craft from 3 thread
    -- by recipe 2 (BoltRecipes), so recipe 3 is not the bolt recipe itself.
    local DUST = 30
    local function ListSetup(extra)
        local opts = {
            recipes = BoltRecipes(),
            reagents = { [1] = { { BOLT, 5 } }, [3] = { { BOLT, 1 }, { DUST, 4 } } },
        }
        for k, v in pairs(extra or {}) do opts[k] = v end
        return Setup(opts)
    end

    it("sums the raw mats of every entry", function()
        local t = ListSetup({ recipes = {} })
        local result = t.ComputeList({ { recipeID = 1, count = 2 }, { recipeID = 3, count = 3 } })
        assert.equals(13, RowOf(result, BOLT).need) -- 5 x 2 + 1 x 3
        assert.equals(12, RowOf(result, DUST).need)
        assert.equals(2, #result.raw)
        assert.equals(2, #result.entries)
        assert.same({ recipeID = 1, name = "Recipe 1", count = 2, yield = 1 }, result.entries[1])
        assert.same({ recipeID = 3, name = "Recipe 3", count = 3, yield = 1 }, result.entries[2])
    end)

    it("uses an owned intermediate's bag stock once across entries", function()
        local t = ListSetup({ owned = { [BOLT] = 5 } })
        local result = t.ComputeList({ { recipeID = 1, count = 1 }, { recipeID = 3, count = 2 } })
        local bolt = RowOf(result, BOLT)
        assert.equals(5, bolt.need) -- all 5 go to recipe 1; recipe 3's 2 bolts are crafted
        assert.equals(0, bolt.short)
        assert.equals(1, StepOf(result, BOLT).crafts)
        assert.equals(3, RowOf(result, THREAD).need)
    end)

    it("lists a reagent's step first even when owned stock covered its first use", function()
        -- Bolts need thread wound first. The one spool owned covers entry 1 but not entry 2.
        local SPOOL = 30
        local t = Setup({
            recipes = {
                [BOLT] = Entry(2, 1, { { id = SPOOL, qty = 1 } }),
                [SPOOL] = Entry(3, 1, { { id = THREAD, qty = 1 } }),
            },
            reagents = { [4] = { { BOLT, 1 } }, [5] = { { BOLT, 1 } } },
            owned = { [SPOOL] = 1 },
        })
        local result = t.ComputeList({ { recipeID = 4, count = 1 }, { recipeID = 5, count = 1 } })
        assert.equals(2, #result.steps)
        assert.same({ id = SPOOL, crafts = 1, yield = 1 }, result.steps[1])
        assert.same({ id = BOLT, crafts = 2, yield = 1 }, result.steps[2])
    end)

    it("merges the craft steps of a shared intermediate into one step", function()
        local t = ListSetup()
        local result = t.ComputeList({ { recipeID = 1, count = 1 }, { recipeID = 3, count = 1 } })
        local bolts = 0
        for _, step in ipairs(result.steps) do if step.id == BOLT then bolts = bolts + 1 end end
        assert.equals(1, bolts)
        -- ceil(5/2) = 3 crafts leave 1 bolt over for recipe 3 -> 9 thread
        assert.equals(3, StepOf(result, BOLT).crafts)
        assert.equals(9, RowOf(result, THREAD).need)
    end)

    describe("leftovers of a batch", function()
        local function Batch(yield, extra)
            local opts = {
                recipes = { [BOLT] = Entry(2, yield, { { id = THREAD, qty = 3 } }) },
                reagents = { [1] = { { BOLT, 1 } }, [3] = { { BOLT, 1 } } },
            }
            for k, v in pairs(extra or {}) do opts[k] = v end
            return Setup(opts)
        end
        local function Both(t, count)
            return t.ComputeList({ { recipeID = 1, count = count or 1 }, { recipeID = 3, count = count or 1 } })
        end

        it("cover a later entry with no extra craft and no row", function()
            local result = Both(Batch(5))
            assert.equals(1, StepOf(result, BOLT).crafts)
            assert.equals(3, RowOf(result, THREAD).need)
            assert.is_nil(RowOf(result, BOLT))
        end)

        it("are used up before another craft is added", function()
            -- 4 + 4 bolts at 5 per craft: 1 left over, then 3 more needed.
            local result = Both(Batch(5), 4)
            assert.equals(2, StepOf(result, BOLT).crafts)
            assert.equals(6, RowOf(result, THREAD).need)
        end)

        it("don't count as owned", function()
            local result = Both(Batch(5, { owned = { [BOLT] = 1 } }), 2)
            local bolt = RowOf(result, BOLT)
            assert.equals(1, bolt.need) -- only the bag part
            assert.equals(1, bolt.have)
            assert.equals(1, StepOf(result, BOLT).crafts)
        end)

        it("are used with useIntermediates off", function()
            local result = Both(Batch(5, { owned = { [BOLT] = 9 }, settings = { useIntermediates = false } }))
            assert.is_nil(RowOf(result, BOLT))
            assert.equals(1, StepOf(result, BOLT).crafts)
        end)

        it("keep a step after the steps that make its reagents", function()
            -- Entry 1 winds a spool with one left over; the bolt for entry 3 uses it.
            local SPOOL = 30
            local t = Batch(1, {
                recipes = {
                    [BOLT] = Entry(2, 1, { { id = SPOOL, qty = 1 } }),
                    [SPOOL] = Entry(5, 2, { { id = THREAD, qty = 1 } }),
                },
                reagents = { [1] = { { SPOOL, 1 } }, [3] = { { BOLT, 1 } } },
            })
            assert.same({ { id = SPOOL, crafts = 1, yield = 2 }, { id = BOLT, crafts = 1, yield = 1 } }, Both(t).steps)
        end)
    end)

    it("uses the entry's saved name over the recipe name", function()
        local t = ListSetup()
        local result = t.ComputeList({ { recipeID = 1, count = 1, name = "Saved" } })
        assert.equals("Saved", result.entries[1].name)
    end)

    it("skips an entry whose reagents can't be read", function()
        local t = ListSetup()
        local result = t.ComputeList({ { recipeID = 999, count = 4 }, { recipeID = 3, count = 1 } })
        assert.equals(1, #result.entries)
        assert.equals(3, result.entries[1].recipeID)
        assert.equals(4, RowOf(result, DUST).need)
    end)

    it("returns nil when no entry can be read", function()
        local t = ListSetup()
        assert.is_nil(t.ComputeList({ { recipeID = 998, count = 1 }, { recipeID = 999, count = 1 } }))
        assert.is_nil(t.ComputeList({}))
    end)

    it("moves the self-reference guard to each entry in turn", function()
        -- Recipe 2 makes TOP; recipe 1 needs a TOP. Listed after recipe 2, recipe 1 still crafts its TOP.
        local t = Setup({
            recipes = { [TOP] = Entry(2, 1, { { id = THREAD, qty = 2 } }) },
            reagents = { [1] = { { TOP, 1 } }, [2] = { { THREAD, 2 } } },
        })
        local result = t.ComputeList({ { recipeID = 2, count = 1 }, { recipeID = 1, count = 1 } })
        assert.is_nil(RowOf(result, TOP))
        assert.equals(4, RowOf(result, THREAD).need)
        assert.equals(1, StepOf(result, TOP).crafts)
    end)
end)

describe("Materials craft list helpers", function()
    local core
    before_each(function()
        local addon = {}
        assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
        core = addon.MaterialsCore
    end)

    describe("ClampCount", function()
        it("rounds down to a whole number", function()
            assert.equals(5, core.ClampCount(5.7))
        end)

        it("raises anything below 1 to 1", function()
            assert.equals(1, core.ClampCount(0))
            assert.equals(1, core.ClampCount(-3))
            assert.equals(1, core.ClampCount(0.5))
        end)

        it("caps at MAX_COUNT, infinity included", function()
            assert.equals(9999, core.MAX_COUNT)
            assert.equals(core.MAX_COUNT, core.ClampCount(core.MAX_COUNT + 1))
            assert.equals(core.MAX_COUNT, core.ClampCount(math.huge))
        end)
    end)

    describe("AddEntry", function()
        it("appends a new entry with its name and clamped count", function()
            local list = {}
            local entry = core.AddEntry(list, 7, 2.9, "Bolt")
            assert.same({ { recipeID = 7, count = 2, name = "Bolt" } }, list)
            assert.equals(list[1], entry)
        end)

        it("adds to an existing entry and keeps its first name", function()
            local list = { { recipeID = 7, count = 2, name = "Bolt" } }
            local entry = core.AddEntry(list, 7, 3, "Other")
            assert.equals(1, #list)
            assert.same({ recipeID = 7, count = 5, name = "Bolt" }, entry)
        end)

        it("caps the summed count at MAX_COUNT", function()
            local list = { { recipeID = 7, count = core.MAX_COUNT - 1 } }
            assert.equals(core.MAX_COUNT, core.AddEntry(list, 7, 5).count)
        end)
    end)

    describe("a saved profession", function()
        it("is filled in once and never replaced", function()
            local list = {}
            core.AddEntry(list, 7, 1, "Bolt")
            assert.is_nil(list[1].profession)
            core.AddEntry(list, 7, 1, "Bolt", 5)
            core.AddEntry(list, 7, 1, "Bolt", 6)
            assert.equals(5, list[1].profession)
        end)

        it("survives a reload only as a number", function()
            local clean = core.SanitizeList({ { recipeID = 1, count = 1, profession = 5 },
                { recipeID = 2, count = 1, profession = "x" } })
            assert.equals(5, clean[1].profession)
            assert.is_nil(clean[2].profession)
        end)
    end)

    describe("SanitizeList", function()
        it("drops entries that aren't tables or lack a numeric recipeID", function()
            local clean = core.SanitizeList({ "junk", { recipeID = "7" }, { count = 2 }, { recipeID = 8, count = 1 } })
            assert.same({ { recipeID = 8, count = 1 } }, clean)
        end)

        it("merges repeats of a recipe in first-seen order", function()
            local clean = core.SanitizeList({
                { recipeID = 8, count = 1, name = "First" },
                { recipeID = 9, count = 4 },
                { recipeID = 8, count = 2, name = "Second" },
            })
            assert.same({ { recipeID = 8, count = 3, name = "First" }, { recipeID = 9, count = 4 } }, clean)
        end)

        it("defaults a missing or unreadable count to 1 and reads numeric strings", function()
            local clean = core.SanitizeList({ { recipeID = 1 }, { recipeID = 2, count = "x" }, { recipeID = 3, count = "3" } })
            assert.equals(1, clean[1].count)
            assert.equals(1, clean[2].count)
            assert.equals(3, clean[3].count)
        end)

        it("drops a name that isn't a string", function()
            assert.is_nil(core.SanitizeList({ { recipeID = 1, count = 1, name = 42 } })[1].name)
        end)

        it("returns a new table and leaves the input alone", function()
            local saved = { { recipeID = 1, count = 0 } }
            local clean = core.SanitizeList(saved)
            assert.are_not.equal(saved, clean)
            assert.equals(0, saved[1].count)
        end)
    end)
end)

describe("ShortageText", function()
    local core

    before_each(function()
        local addon = {}
        assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
        core = addon.MaterialsCore
    end)

    it("lists each shortage in the breakdown's order, leaving out what is covered", function()
        assert.equals("12x Copper Bar\n3x item:7", core.ShortageText({ raw = {
            { name = "Copper Bar", need = 20, have = 8, short = 12 },
            { name = "item:7", need = 3, have = 0, short = 3 },
            { name = "Rough Stone", need = 2, have = 5, short = 0 },
        } }))
    end)

    it("is nil with nothing short or no breakdown", function()
        assert.is_nil(core.ShortageText({ raw = { { name = "Rough Stone", short = 0 } } }))
        assert.is_nil(core.ShortageText({ raw = {} }))
        assert.is_nil(core.ShortageText(nil))
    end)
end)
