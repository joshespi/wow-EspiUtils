-- Specs for the section order and move planners in BagPlan.lua, with plain tables for bags and
-- items. Run with: busted spec/bagplan_spec.lua
-- spec/bagrules_spec.lua covers whole sorts.

local helpers = require("helpers")

describe("BagPlan", function()
    local restore, Plan, ID

    before_each(function()
        restore = helpers.SaveGlobals({ "bit" })
        -- Lua 5.4 has no bit library.
        _G.bit = { band = function(a, b)
            local out, place = 0, 1
            while a > 0 and b > 0 do
                if a % 2 == 1 and b % 2 == 1 then out = out + place end
                a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
            end
            return out
        end }
        local addon = {}
        assert(loadfile("BagPlan.lua"))("EspiUtils", addon)
        Plan = addon.BagPlan
        ID = Plan.ID
    end)
    after_each(function() restore() end)

    -- A record as Classify makes it. The link is the name, so a key reads "apple:5".
    local function Rec(name, count, fields)
        local rec = {
            itemID = 1, link = name, name = name, count = count or 1, section = ID.OTHER,
            maxStack = 20, quality = 1, ilvl = 0, slotOrder = 99, setRank = 0, reqLevel = 0,
            classID = 0, subClassID = 0, family = 0, reagent = false, isBag = false,
        }
        for k, v in pairs(fields or {}) do rec[k] = v end
        rec.key = Plan.Key(rec.link, rec.count)
        return rec
    end

    -- A region of n slots in one bag; general unless fields say otherwise.
    local function Region(bag, n, fields)
        local region = { slots = {}, n = n, general = true }
        for slot = 1, n do region.slots[slot] = { bag = bag, slot = slot } end
        for k, v in pairs(fields or {}) do region[k] = v end
        return region
    end

    local function Special(bag, n, family)
        return Region(bag, n, { general = false, family = family, reagent = family == 0 })
    end

    -- Each move as "bag/slot>bag/slot", with "xN" for a split, then the keys left behind.
    local function Moves(plan)
        local out = {}
        for i, m in ipairs(plan) do
            out[i] = ("%d/%d>%d/%d%s [%s] [%s]"):format(m.from.bag, m.from.slot, m.to.bag, m.to.slot,
                m.amount and " x" .. m.amount or "", m.fromKey, m.toKey)
        end
        return out
    end

    -- Position -> name, "-" where empty.
    local function Names(des, n)
        local out = {}
        for i = 1, n do out[i] = des[i] and des[i].name or "-" end
        return table.concat(out, " ")
    end

    local function Layout() return Plan.SortLayout(Plan.DefaultOrder(true)) end

    describe("section order", function()
        it("pins Conjured, Junk and Bound Gear to the bottom only when asked", function()
            assert.same({ top = { 1, 2, 3, 4, 5, 6, 7, 8, 12 }, bottom = { 9, 10, 11 } }, Plan.DefaultOrder(true))
            assert.same({ top = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }, bottom = {} }, Plan.DefaultOrder(false))
        end)

        it("adds sections missing from a saved order to the top", function()
            local order = { top = { 7, 1, 2, 3, 4, 5, 6 }, bottom = { 8, 9, 10 } }
            local valid, added = Plan.NormalizeOrder(order)
            assert.is_true(valid)
            assert.same({ [11] = true, [12] = true }, added)
            assert.same({ top = { 7, 1, 2, 3, 4, 5, 6, 11, 12 }, bottom = { 8, 9, 10 } }, order)
        end)

        it("rejects a broken order", function()
            assert.is_false(Plan.NormalizeOrder(nil))
            assert.is_false(Plan.NormalizeOrder({ top = {} }))
            assert.is_false(Plan.NormalizeOrder({ top = { 1, 1 }, bottom = {} }))
            assert.is_false(Plan.NormalizeOrder({ top = { 1 }, bottom = { 1 } }))
            assert.is_false(Plan.NormalizeOrder({ top = { 13 }, bottom = {} }))
            assert.is_false(Plan.NormalizeOrder({ top = { "1" }, bottom = {} }))
            assert.is_false(Plan.NormalizeOrder({ top = { 1, x = 2 }, bottom = {} }))
        end)

        it("finds and moves a section", function()
            local order = { top = { 1, 2, 3 }, bottom = { 4 } }
            assert.same({ "bottom", 1 }, { Plan.FindSection(order, 4) })
            assert.is_nil(Plan.FindSection(order, 5))
            Plan.MoveSection(order, 1, "bottom", 2)
            Plan.MoveSection(order, 3, "top", 1)
            Plan.MoveSection(order, 5, "top", 1) -- not in the order: nothing to move
            assert.same({ top = { 3, 2 }, bottom = { 4, 1 } }, order)
        end)

        it("ranks sections top to bottom", function()
            assert.same({ rank = { [3] = 1, [1] = 2, [2] = 3 }, bottom = { [3] = false, [1] = false, [2] = true } },
                Plan.SortLayout({ top = { 3, 1 }, bottom = { 2 } }))
        end)
    end)

    describe("BuildDesired", function()
        it("puts top sections first and bottom sections in the last slots", function()
            local recs = { [2] = Rec("junk", 1, { section = ID.JUNK }), [3] = Rec("pear"),
                [5] = Rec("apple"), [6] = Rec("water", 1, { section = ID.CONJURED }) }
            assert.equal("apple pear - - water junk", Names(Plan.BuildDesired(Region(0, 6), recs, Layout()), 6))
        end)

        it("follows the order given", function()
            local recs = { Rec("apple"), Rec("letter", 1, { section = ID.QUEST }) }
            local layout = Plan.SortLayout({ top = { ID.QUEST, ID.OTHER }, bottom = {} })
            assert.equal("letter apple -", Names(Plan.BuildDesired(Region(0, 3), recs, layout), 3))
        end)

        it("ignores the order and the bottom side in a special bag", function()
            local recs = { [2] = Rec("junk", 1, { section = ID.JUNK }), [3] = Rec("herb") }
            assert.equal("herb junk - -", Names(Plan.BuildDesired(Special(5, 4, 0), recs, Layout()), 4))
        end)
    end)

    describe("PlanMerges", function()
        local function Merges(recs, tried, n)
            local plan, region = {}, Region(0, n or #recs)
            Plan.PlanMerges(region, recs, tried and tried(region.slots) or {}, plan)
            return Moves(plan)
        end

        it("pours the last partial stack into the first", function()
            assert.same({ "0/3>0/1 [] [apple:12]" }, Merges({ Rec("apple", 5), Rec("apple", 6), Rec("apple", 7) }))
        end)

        it("splits off only what fits", function()
            assert.same({ "0/2>0/1 x5 [apple:3] [apple:20]" }, Merges({ Rec("apple", 15), Rec("apple", 8) }))
        end)

        it("plans one merge per item", function()
            assert.same({ "0/3>0/1 [] [apple:2]", "0/4>0/2 [] [bread:2]" },
                Merges({ Rec("apple"), Rec("bread"), Rec("apple"), Rec("bread") }))
        end)

        it("leaves full, locked and unloaded stacks alone", function()
            assert.same({}, Merges({ Rec("apple", 5), Rec("apple", 20), Rec("apple", 5, { locked = true }) }))
            local unloaded = Rec("apple", 5)
            unloaded.maxStack = nil
            assert.same({}, Merges({ Rec("apple", 5), unloaded }))
        end)

        it("skips pairs the game refused", function()
            local recs = { Rec("apple", 5), Rec("apple", 6), Rec("apple", 7) }
            assert.same({ "0/2>0/1 [] [apple:11]" },
                Merges(recs, function(s) return { [s[1]] = { [s[3]] = true } } end))
            assert.same({ "0/3>0/2 [] [apple:13]" },
                Merges(recs, function(s) return { [s[1]] = { [s[2]] = true, [s[3]] = true } } end))
        end)
    end)

    describe("PlanFills", function()
        local HERBS = 32

        local function Fills(regions, snaps, fillTried)
            local plan = {}
            Plan.PlanFills(regions, snaps, fillTried or {}, plan)
            return Moves(plan), plan
        end

        it("fills free slots of a profession bag with its item family", function()
            local recs = { Rec("apple"), Rec("herb", 1, { family = HERBS }), Rec("root", 1, { family = HERBS + 1 }) }
            assert.same({ "0/2>3/2 [] [herb:1]", "0/3>3/3 [] [root:1]" },
                (Fills({ Region(0, 3), Special(3, 3, HERBS) }, { recs, { Rec("old") } })))
        end)

        it("fills the reagent bag with reagents, but no camping items or bags", function()
            local reagent = { reagent = true }
            local recs = { Rec("apple"), Rec("ore", 1, reagent),
                Rec("tent", 1, { reagent = true, section = ID.CAMPING }), Rec("bag", 1, { reagent = true, isBag = true }) }
            assert.same({ "0/2>5/1 [] [ore:1]" }, (Fills({ Region(0, 4), Special(5, 4, 0) }, { recs, {} })))
        end)

        it("stops when the bag is full", function()
            local recs = { Rec("herb", 1, { family = HERBS }), Rec("root", 1, { family = HERBS }) }
            assert.same({ "0/1>3/1 [] [herb:1]" }, (Fills({ Region(0, 2), Special(3, 1, HERBS) }, { recs, {} })))
        end)

        it("sends an item to only one of two bags it fits", function()
            local recs = { Rec("herb", 1, { family = HERBS, reagent = true }) }
            assert.same({ "0/1>3/1 [] [herb:1]" },
                (Fills({ Region(0, 1), Special(3, 1, HERBS), Special(5, 1, 0) }, { recs, {}, {} })))
        end)

        it("leaves locked items and moves already tried", function()
            local regions = { Region(0, 2), Special(3, 2, HERBS) }
            local snaps = { { Rec("herb", 1, { family = HERBS }),
                Rec("root", 1, { family = HERBS, locked = true }) }, {} }
            local moves, plan = Fills(regions, snaps)
            assert.same({ "0/1>3/1 [] [herb:1]" }, moves)
            assert.same({}, (Fills(regions, snaps, { [plan[1].id] = true })))
        end)

        it("does nothing without general bags", function()
            local recs = { Rec("herb", 1, { family = HERBS }) }
            assert.same({}, (Fills({ Special(3, 1, HERBS), Special(4, 1, HERBS) }, { recs, {} })))
        end)
    end)

    describe("PlanOrder", function()
        it("swaps each wrong slot at most once", function()
            local plan = {}
            local stuck = Plan.PlanOrder(Region(0, 3), { Rec("cherry"), Rec("apple"), Rec("bread") }, Layout(), plan)
            assert.equal(0, stuck)
            -- bread has to wait: its slot is used by the first swap
            assert.same({ "0/2>0/1 [cherry:1] [apple:1]" }, Moves(plan))
        end)

        it("moves into an empty slot", function()
            local plan = {}
            Plan.PlanOrder(Region(0, 3), { [3] = Rec("apple") }, Layout(), plan)
            assert.same({ "0/3>0/1 [] [apple:1]" }, Moves(plan))
        end)

        it("plans nothing when sorted, whichever equal stack is where", function()
            local plan = {}
            assert.equal(0, Plan.PlanOrder(Region(0, 3), { Rec("apple", 20), Rec("apple", 20), Rec("bread") }, Layout(), plan))
            assert.same({}, plan)
        end)

        it("counts locked items out of place and leaves them", function()
            local plan = {}
            local recs = { Rec("bread", 1, { locked = true }), Rec("apple") }
            assert.equal(1, Plan.PlanOrder(Region(0, 2), recs, Layout(), plan))
            assert.same({}, plan)
        end)

        it("keeps the region's desired layout until it is cleared", function()
            local region, recs = Region(0, 2), { Rec("bread"), Rec("apple") }
            Plan.PlanOrder(region, recs, Layout(), {})
            local des = region.des
            assert.equal("apple bread", Names(des, 2))
            Plan.PlanOrder(region, recs, Layout(), {})
            assert.equal(des, region.des)
        end)
    end)
end)
