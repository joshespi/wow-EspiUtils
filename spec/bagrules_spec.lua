-- Specs for the bag sort in BagRules.lua. Run with: busted spec/bagrules_spec.lua
-- The bags are the fake client from fakebags.lua. The specs start a sort with the chat command
-- or the Clean Up button, let it run, and check where the items ended up.

local helpers = require("helpers")
local fakebags = require("fakebags")

local WEAPON, ARMOR, QUEST_CLASS = 2, 4, 12
local HERBS = 32 -- item family of herbs and herb bags
local R = fakebags.REAGENT_BAG

-- One or more items per group, named so the group is clear.
local HEARTHSTONE, SLEEPING_BAG, PICK, POLE = 6948, 211527, 2901, 300
local SET_HELM, SET_BOOTS, SHROUD, HEIR = 310, 311, 63352, 320
local APPLE, BREAD, CARROT = 330, 331, 332
local GREEN_RING, BOUND_SWORD, BOUND_CAP = 340, 350, 351
local WATER, RAG, LETTER, HERB, ORE = 360, 370, 380, 390, 391

local ITEMS = {
    [HEARTHSTONE] = { name = "Hearthstone" },
    [SLEEPING_BAG] = { name = "Cozy Sleeping Bag" },
    [PICK] = { name = "Mining Pick", classID = WEAPON, equipLoc = "INVTYPE_WEAPON" },
    [POLE] = { name = "Fishing Pole", classID = WEAPON, subClassID = 20, equipLoc = "INVTYPE_2HWEAPON" },
    [SET_HELM] = { name = "Set Helm", classID = ARMOR, equipLoc = "INVTYPE_HEAD" },
    [SET_BOOTS] = { name = "Set Boots", classID = ARMOR, equipLoc = "INVTYPE_FEET" },
    [SHROUD] = { name = "Shroud of Cooperation", classID = ARMOR, equipLoc = "INVTYPE_CLOAK" },
    [HEIR] = { name = "Heirloom Axe", classID = WEAPON, equipLoc = "INVTYPE_WEAPON", quality = 7 },
    [APPLE] = { name = "Apple", maxStack = 20 },
    [BREAD] = { name = "Bread", maxStack = 20 },
    [CARROT] = { name = "Carrot", maxStack = 20 },
    [GREEN_RING] = { name = "Green Ring", classID = ARMOR, equipLoc = "INVTYPE_FINGER", quality = 2 },
    [BOUND_SWORD] = { name = "Bound Sword", classID = WEAPON, equipLoc = "INVTYPE_WEAPON" },
    [BOUND_CAP] = { name = "Bound Cap", classID = ARMOR, equipLoc = "INVTYPE_HEAD" },
    [WATER] = { name = "Conjured Water", maxStack = 20, conjured = true },
    [RAG] = { name = "Rag", quality = 0 },
    [LETTER] = { name = "Letter", classID = QUEST_CLASS },
    [HERB] = { name = "Herb", maxStack = 20, reagent = true, family = HERBS },
    [ORE] = { name = "Ore", maxStack = 20, reagent = true },
}

-- Numbered items that sort in number order, for bags with many items: 1001, 1002, ...
local FILLER = 1000

local bags, addon, db, restore

-- opts: the fakebags options, plus fill = { [bag] = list }, saved (the saved settings) and
-- defs (more items). filler: the fields every numbered item gets.
local function Setup(opts)
    bags = fakebags.New(opts)
    for id, def in pairs(ITEMS) do bags:Define(id, def) end
    for i = 1, 60 do
        local def = { name = ("Filler %02d"):format(i) }
        for k, v in pairs(opts.filler or {}) do def[k] = v end
        bags:Define(FILLER + i, def)
    end
    for id, def in pairs(opts.defs or {}) do bags:Define(id, def) end
    for bag, list in pairs(opts.fill or {}) do bags:Fill(bag, list) end
    bags:Install()
    addon = helpers.FakeAddon()
    assert(loadfile("BagPlan.lua"))("EspiUtils", addon)
    assert(loadfile("BagRulesCore.lua"))("EspiUtils", addon)
    assert(loadfile("BagSort.lua"))("EspiUtils", addon)
    assert(loadfile("BagRules.lua"))("EspiUtils", addon)
    addon.InitBagRules(opts.saved or {})
    db = addon.Bags.GetSettings()
    bags:Fire("PLAYER_LOGIN")
end

-- The bag slots first..last as a list of numbered items; step -1 for reverse order.
local function Numbered(first, last, step)
    local list = {}
    for i = first, last, step or 1 do list[#list + 1] = FILLER + i end
    return list
end

-- The text Show gives for a list of numbered items (and other words) in size slots.
local function Text(list, size)
    local words = {}
    for i = 1, size do words[i] = tostring(list[i] or "-") end
    return table.concat(words, " ")
end

local function LastLog() return db.log[#db.log] end

-- Runs a sort to the end. Every item must still be there, and the result line must count each
-- drop the fake saw. start starts it; without it the chat command does.
local function Sort(start)
    local before, drops = bags:Totals(), bags.drops
    if start then start() else addon.HandleBagsCommand("sort") end
    local ticks = bags:Run()
    assert.are.same(before, bags:Totals())
    assert.is_nil(bags.cursor)
    local moves, merges = LastLog():match("^sorted: (%d+) moves, (%d+) merges")
    if moves then
        assert.are.equal(bags.drops - drops, moves + merges)
    else
        assert.are.equal("already sorted", LastLog():match("^already sorted"))
        assert.are.equal(drops, bags.drops)
    end
    return ticks
end

describe("bag sort", function()
    before_each(function() restore = helpers.SaveGlobals(fakebags.GLOBALS) end)
    after_each(function() restore() end)

    describe("fake bags", function()
        local function Drop(a, b, amount)
            if amount then _G.C_Container.SplitContainerItem(0, a, amount) else _G.C_Container.PickupContainerItem(0, a) end
            _G.C_Container.PickupContainerItem(0, b)
        end

        it("keeps both slots locked and unchanged until a swap lands", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { APPLE, BREAD } } })
            Drop(1, 2)
            assert.is_nil(bags.cursor)
            assert.are.equal("330 331 -", bags:Show(0))
            assert.is_true(_G.C_Container.GetContainerItemInfo(0, 1).isLocked)
            _G.C_Container.PickupContainerItem(0, 1) -- locked: nothing happens
            assert.is_nil(bags.cursor)
            bags:Tick()
            assert.are.equal("331 330 -", bags:Show(0))
            assert.is_false(_G.C_Container.GetContainerItemInfo(0, 1).isLocked)
        end)

        it("merges up to the max stack and leaves the rest in the source", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { { APPLE, 15 }, { APPLE, 12 } } } })
            Drop(2, 1)
            bags:Tick()
            assert.are.equal("330x20 330x7 -", bags:Show(0))
            Drop(2, 1) -- onto a full stack: swaps
            bags:Tick()
            assert.are.equal("330x7 330x20 -", bags:Show(0))
            Drop(2, 3, 5) -- part of a stack into an empty slot
            bags:Tick()
            assert.are.equal("330x7 330x15 330x5", bags:Show(0))
        end)

        it("delivers item data and tooltips late", function()
            Setup({ slots = { [0] = 1 }, defs = { [430] = { name = "Late", maxStack = 5, infoAt = 1, tooltipAt = 2 } },
                fill = { [0] = { 430 } } })
            assert.is_nil(_G.C_Item.GetItemInfo(430))
            assert.is_nil(_G.C_Container.GetContainerItemInfo(0, 1).itemName)
            bags:Tick()
            assert.are.equal("Late", (_G.C_Item.GetItemInfo(430)))
            assert.are.equal(5, _G.C_Item.GetItemMaxStackSizeByID(430))
            assert.is_nil(_G.C_TooltipInfo.GetBagItem(0, 1))
            bags:Tick()
            assert.are.equal("Late", _G.C_TooltipInfo.GetBagItem(0, 1).lines[1].leftText)
        end)

        it("lays the combined buttons out from the bottom right, without the reagent bag", function()
            Setup({ slots = { [0] = 8, [1] = 4, [R] = 3 }, combined = true })
            assert.are.equal(12, #bags.buttons)
            local last, first = bags:Button(1, 4), bags:Button(0, 1)
            assert.is_true(last.left > bags:Button(1, 3).left)
            assert.are.equal(last.top, bags:Button(0, 3).top) -- the tenth button ends the bottom row
            assert.is_true(bags:Button(0, 2).top > last.top)
            assert.is_true(first.top > last.top and first.left < bags:Button(0, 2).left)
            assert.are.equal(last.left, bags:Button(0, 2).left)
            assert.is_nil(bags:Button(R, 1))
        end)
    end)

    describe("order", function()
        it("sorts mixed bags into the default groups, empty slots between top and bottom", function()
            Setup({
                slots = { [0] = 10, [1] = 8 },
                sets = { { "Tank" } },
                fill = {
                    [0] = { RAG, { BOUND_SWORD, 1, { bound = true } }, { CARROT, 3 }, { WATER, 5 }, GREEN_RING, false,
                        LETTER, PICK, HEARTHSTONE, SLEEPING_BAG },
                    [1] = { HEIR, { BOUND_CAP, 1, { bound = true } }, { SET_HELM, 1, { bound = true, set = "Tank" } },
                        false, { SHROUD, 1, { bound = true } }, { APPLE, 2 } },
                },
            })
            Sort()
            -- camping, tools, set, use-effect gear, heirloom, other by name, tradeable, quest
            assert.are.equal("211527 2901 310 63352 320 330x2 332x3 6948 340 380", bags:Show(0))
            -- conjured, junk, bound gear by slot
            assert.are.equal("- - - - 360x5 370 351 350", bags:Show(1))
        end)

        it("keeps the engineer's screwdriver with the other tools", function()
            Setup({
                slots = { [0] = 4 },
                defs = { [10498] = { name = "Gyromatic Micro-Adjustor" } },
                fill = { [0] = { APPLE, 10498, PICK } },
            })
            Sort()
            assert.are.equal("2901 10498 330 -", bags:Show(0))
        end)

        it("leaves sorted bags alone", function()
            Setup({ slots = { [0] = 4 }, fill = { [0] = { APPLE, BREAD, false, RAG } } })
            Sort()
            assert.are.equal("330 331 - 370", bags:Show(0))
            assert.are.equal("already sorted", LastLog())
            assert.are.same({ "already sorted" }, addon.messages)
        end)

        it("follows the saved group order", function()
            Setup({
                slots = { [0] = 6 },
                fill = { [0] = { APPLE, LETTER, RAG, GREEN_RING } },
                saved = { order = { top = { 10, 12, 1, 2, 3, 4, 5, 6, 9, 11 }, bottom = { 8, 7 } } },
            })
            Sort()
            assert.are.equal("370 380 - - 340 330", bags:Show(0))
        end)

        it("puts items of a group that is off in Other or Tradeable Gear", function()
            Setup({
                slots = { [0] = 12 },
                sets = { { "Tank" } },
                saved = { hearthFirst = false, camping = false, tools = false, setGear = false, toyGear = false,
                    heirloom = false, conjured = false, splitBound = false, junk = false, questItems = false },
                fill = { [0] = { { BOUND_CAP, 1, { bound = true } }, { SET_BOOTS, 1, { set = "Tank" } }, HEIR, PICK,
                    SHROUD, RAG, WATER, SLEEPING_BAG, LETTER } },
            })
            Sort()
            -- Other: by class (quest 12 before miscellaneous 15), quality, then name.
            -- Gear: head, cloak, feet, weapons by quality.
            assert.are.equal("380 360 211527 370 351 63352 311 320 2901 - - -", bags:Show(0))
        end)

        it("gives the Hearthstone its own group when that is on", function()
            Setup({ slots = { [0] = 4 }, fill = { [0] = { APPLE, SLEEPING_BAG, HEARTHSTONE } }, saved = { hearthFirst = true } })
            Sort()
            assert.are.equal("6948 211527 330 -", bags:Show(0))
        end)

        it("groups set gear by set: spec sets first, then by name, unknown sets last", function()
            Setup({
                slots = { [0] = 5 },
                sets = { { "Zeal" }, { "Alt" }, { "Main", 2 } },
                fill = { [0] = { { SET_HELM, 1, { set = "Gone" } }, { SET_BOOTS, 1, { set = "Zeal" } },
                    { SET_HELM, 1, { set = "Alt", link = "alt" } }, { BOUND_CAP, 1, { set = "Zeal, Main" } } } },
            })
            Sort()
            assert.are.equal("351 310 311 310 -", bags:Show(0))
            assert.are.equal("alt", bags.contents[0][2].link)
        end)

        it("treats Warbound gear as tradeable", function()
            Setup({
                slots = { [0] = 5 },
                defs = { [400] = { name = "Account Cap", classID = ARMOR, equipLoc = "INVTYPE_HEAD", bindType = 8 } },
                fill = { [0] = { { BOUND_SWORD, 1, { bound = true } }, { BOUND_CAP, 1, { bound = true, warbound = true } },
                    { 400, 1, { bound = true } } } },
            })
            Sort()
            assert.are.equal("400 351 - - 350", bags:Show(0))
        end)

        describe("required level", function()
            local HIGH_CAP, LOW_CAP, LOW_BOOTS, LOW_SWORD = 410, 411, 412, 413
            local defs = {
                [HIGH_CAP] = { name = "High Cap", classID = ARMOR, equipLoc = "INVTYPE_HEAD", minLevel = 60 },
                [LOW_CAP] = { name = "Low Cap", classID = ARMOR, equipLoc = "INVTYPE_HEAD", minLevel = 20 },
                [LOW_BOOTS] = { name = "Low Boots", classID = ARMOR, equipLoc = "INVTYPE_FEET", minLevel = 20 },
                [LOW_SWORD] = { name = "Low Sword", classID = WEAPON, equipLoc = "INVTYPE_WEAPON", minLevel = 9, quality = 3 },
            }

            it("sorts tradeable gear lowest first, then by slot", function()
                Setup({ slots = { [0] = 5 }, defs = defs, fill = { [0] = { HIGH_CAP, LOW_BOOTS, LOW_CAP, LOW_SWORD } } })
                Sort()
                assert.are.equal("413 411 412 410 -", bags:Show(0))
            end)

            it("leaves bound gear in slot order", function()
                local bound = { bound = true }
                Setup({ slots = { [0] = 5 }, defs = defs,
                    fill = { [0] = { { LOW_SWORD, 1, bound }, { LOW_BOOTS, 1, bound }, { HIGH_CAP, 1, bound } } } })
                Sort()
                assert.are.equal("- - 410 412 413", bags:Show(0))
            end)

            it("covers Warbound gear", function()
                local warbound = { bound = true, warbound = true }
                Setup({ slots = { [0] = 4 }, defs = defs,
                    fill = { [0] = { { HIGH_CAP, 1, warbound }, LOW_BOOTS, { LOW_SWORD, 1, warbound } } } })
                Sort()
                assert.are.equal("413 412 410 -", bags:Show(0))
            end)

            it("covers bound gear when Bound Gear is off", function()
                local bound = { bound = true }
                Setup({ slots = { [0] = 4 }, defs = defs, saved = { splitBound = false },
                    fill = { [0] = { { HIGH_CAP, 1, bound }, LOW_BOOTS, { LOW_SWORD, 1, bound } } } })
                Sort()
                assert.are.equal("413 412 410 -", bags:Show(0))
            end)

            it("reads the level of each copy from its link", function()
                Setup({ slots = { [0] = 4 }, defs = defs,
                    fill = { [0] = { { LOW_CAP, 1, { link = "a", minLevel = 40 } }, LOW_BOOTS,
                        { LOW_CAP, 1, { link = "b", minLevel = 10 } } } } })
                Sort()
                assert.are.equal("411 412 411 -", bags:Show(0))
                assert.are.equal("b", bags.contents[0][1].link)
            end)

            it("places gear whose data loads during the sort", function()
                local late = { [HIGH_CAP] = defs[HIGH_CAP], [LOW_CAP] = defs[LOW_CAP], [LOW_SWORD] = defs[LOW_SWORD],
                    [LOW_BOOTS] = { name = "Low Boots", classID = ARMOR, equipLoc = "INVTYPE_FEET", minLevel = 20, infoAt = 3 } }
                local fill = Numbered(30, 1, -1)
                for _, id in ipairs({ HIGH_CAP, LOW_BOOTS, LOW_CAP, LOW_SWORD }) do table.insert(fill, 1, id) end
                Setup({ slots = { [0] = 34 }, defs = late, fill = { [0] = fill } })
                Sort()
                assert.is_truthy(bags:Show(0):find("413 411 412 410$"), bags:Show(0))
            end)
        end)

        it("breaks ties by quality, item level, name, ID, then stack size", function()
            Setup({
                slots = { [0] = 8 },
                defs = {
                    [401] = { name = "Same", quality = 1, ilvl = 10 }, [402] = { name = "Same", quality = 1, ilvl = 10 },
                    [403] = { name = "Aged", quality = 1, ilvl = 20 }, [404] = { name = "Zinc", quality = 3, ilvl = 1 },
                    [405] = { name = "Early", quality = 1, ilvl = 10 },
                },
                -- different links keep the two apple stacks from merging
                fill = { [0] = { { APPLE, 2, { link = "a" } }, 402, 401, { APPLE, 9, { link = "b" } }, 405, 403, 404 } },
            })
            Sort()
            assert.are.equal("404 403 405 401 402 330x9 330x2 -", bags:Show(0))
        end)

        it("preview counts the groups and moves nothing", function()
            Setup({ slots = { [0] = 5 }, fill = { [0] = { RAG, { APPLE, 3 }, BREAD, LETTER } } })
            addon.HandleBagsCommand("preview")
            assert.are.equal("4 items in 5 general slots", addon.messages[1])
            assert.are.equal("Top", addon.messages[2])
            local text = table.concat(addon.messages, "\n")
            for _, line in ipairs({ "Other: 2", "Quest Items: 1", "Junk: 1", "Bound Gear: 0" }) do
                assert.is_truthy(text:find(line, 1, true), line)
            end
            assert.are.equal(0, bags.drops)
        end)
    end)

    describe("stacks", function()
        it("merges partial stacks and sorts what is left", function()
            Setup({
                slots = { [0] = 5, [1] = 4 },
                fill = { [0] = { { BREAD, 15 }, { APPLE, 8 }, { BREAD, 15 }, { CARROT, 20 } }, [1] = { { APPLE, 6 }, { BREAD, 15 } } },
            })
            Sort()
            assert.are.equal("330x14 331x20 331x20 331x5 332x20", bags:Show(0))
            assert.are.equal("- - - -", bags:Show(1))
        end)

        it("merges more than 12 items over several steps", function()
            local list = {}
            for i = 15, 1, -1 do list[#list + 1] = { FILLER + i, 3 } end
            for i = 1, 15 do list[#list + 1] = { FILLER + i, 4 } end
            Setup({ slots = { [0] = 32 }, filler = { maxStack = 20 }, fill = { [0] = list } })
            Sort()
            local want = {}
            for i = 1, 15 do want[i] = (FILLER + i) .. "x7" end
            assert.are.equal(Text(want, 32), bags:Show(0))
            assert.are.equal(12, bags.perTick[1])
            assert.are.equal(3, bags.perTick[2])
            assert.are.equal("15", LastLog():match("(%d+) merges"))
        end)

        it("doesn't merge a stack locked by something else", function()
            Setup({ slots = { [0] = 4 }, fill = { [0] = { { APPLE, 5 }, { APPLE, 4, { locked = true } }, { APPLE, 3 } } } })
            Sort()
            assert.are.equal("330x8 330x4 - -", bags:Show(0))
        end)
    end)

    describe("stacks that swap instead of merging", function()
        it("don't keep the sort running", function()
            Setup({
                slots = { [0] = 5 },
                defs = { [440] = { name = "Bond", maxStack = 20, noMerge = true } },
                fill = { [0] = { BREAD, { 440, 2 }, { 440, 6 }, APPLE } },
            })
            local ticks = Sort()
            assert.are.equal("330 440x6 440x2 331 -", bags:Show(0))
            assert.is_true(ticks < 20, ticks .. " ticks")
        end)
    end)

    describe("moves per step", function()
        it("never sends more than 12, and finishes a messy bag", function()
            Setup({ slots = { [0] = 30, [1] = 30 }, fill = { [0] = Numbered(60, 31, -1), [1] = Numbered(30, 1, -1) } })
            Sort()
            assert.are.equal(Text(Numbered(1, 30), 30), bags:Show(0))
            assert.are.equal(Text(Numbered(31, 60), 30), bags:Show(1))
            assert.are.same({ 12, 12, 6 }, bags.perTick) -- 60 reversed items are 30 swaps
            -- the steps that ran out of moves carry one pass on; the second pass finds nothing left
            assert.are.equal("2", LastLog():match("(%d+) passes"))
        end)

        it("shares the limit between the general bags and the special bags", function()
            local function Mess() return Numbered(20, 1, -1) end
            Setup({
                slots = { [0] = 20, [1] = 20, [R] = 20 }, families = { [1] = HERBS },
                filler = { family = HERBS, reagent = true },
                fill = { [0] = Mess(), [1] = Mess(), [R] = Mess() },
            })
            Sort()
            for _, bag in ipairs({ 0, 1, R }) do assert.are.equal(Text(Numbered(1, 20), 20), bags:Show(bag)) end
            assert.are.equal(12, bags:MostPerTick())
            assert.are.equal(30, bags.drops)
        end)

        it("waits for the locks of one step before the next", function()
            Setup({ slots = { [0] = 40 }, lockTicks = 5, fill = { [0] = Numbered(40, 1, -1) } })
            local ticks = Sort()
            assert.are.equal(Text(Numbered(1, 40), 40), bags:Show(0))
            assert.are.same({ 12, 8 }, bags.perTick)
            assert.is_true(ticks >= 11, "sent moves while slots were locked")
        end)
    end)

    describe("stopping", function()
        it("stops when combat starts, and a later sort finishes the job", function()
            Setup({ slots = { [0] = 40 }, fill = { [0] = Numbered(40, 1, -1) } })
            local before = bags:Totals()
            addon.HandleBagsCommand("sort")
            bags:Tick()
            bags:Fire("PLAYER_REGEN_DISABLED")
            assert.are.equal("sort stopped: combat started", LastLog():match("^[^(]+%f[ ]"))
            assert.is_true(bags:Idle())
            bags:Tick()
            assert.are.equal(12, bags.drops)
            assert.are.same(before, bags:Totals())

            addon.HandleBagsCommand("sort")
            bags:Run()
            assert.are.equal(Text(Numbered(1, 40), 40), bags:Show(0))
        end)

        it("refuses to start in combat, with an item on the cursor, or twice", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } } })
            bags.combat = true
            addon.HandleBagsCommand("sort")
            bags.combat = false
            _G.C_Container.PickupContainerItem(0, 1)
            addon.HandleBagsCommand("sort")
            _G.ClearCursor()
            assert.is_true(bags:Idle())
            addon.HandleBagsCommand("sort")
            addon.HandleBagsCommand("sort")
            assert.are.same({ "can't sort in combat", "drop the item on your cursor first", "already sorting" }, addon.messages)
            bags:Run()
            assert.are.equal("330 331 -", bags:Show(0))
        end)

        it("stops when the player picks something up", function()
            Setup({ slots = { [0] = 41 }, fill = { [0] = Numbered(40, 1, -1) } })
            addon.HandleBagsCommand("sort")
            bags:Tick()
            _G.C_Container.PickupContainerItem(0, 20) -- not one of the slots in the first 12 swaps
            assert.is_not_nil(bags.cursor)
            bags:Run()
            assert.are.equal("sort stopped: something is on your cursor", LastLog():match("^[^(]+%f[ ]"))
            assert.are.equal(12, bags.drops)
        end)

        it("stops on command", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } } })
            addon.HandleBagsCommand("stop")
            addon.HandleBagsCommand("sort")
            addon.HandleBagsCommand("stop")
            assert.is_true(bags:Idle())
            assert.are.same({ "not sorting", "sort stopped: cancelled (pass 0, 0 moves)" }, addon.messages)
            assert.are.equal("331 330 -", bags:Show(0))
        end)

        it("times out when a lock never clears", function()
            Setup({ slots = { [0] = 3 }, lockTicks = math.huge, fill = { [0] = { BREAD, APPLE } } })
            addon.HandleBagsCommand("sort")
            local start = bags.time
            bags:Run()
            assert.is_truthy(LastLog():find("^sort stopped: timed out waiting for items to unlock"))
            assert.are.equal(1, bags.drops)
            local waited = bags.time - start
            assert.is_true(waited > 3 and waited < 3.5, "waited " .. waited)
        end)

        it("gives up when something keeps undoing it", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } } })
            addon.HandleBagsCommand("sort")
            bags:Run(function()
                bags.pending = {} -- the server drops the swap: the slots unlock unchanged
            end)
            assert.is_truthy(LastLog():find("^sort stopped: gave up after %d+ "), LastLog())
        end)

        it("stops on an error inside a step and clears the cursor", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } } })
            local pickup = _G.C_Container.PickupContainerItem
            _G.C_Container.PickupContainerItem = function(bag, slot)
                if bags.cursor then error("boom") end -- between the two pickups
                pickup(bag, slot)
            end
            addon.HandleBagsCommand("sort")
            bags:Tick()
            assert.is_nil(bags.cursor)
            assert.is_true(bags:Idle())
            assert.is_truthy(LastLog():find("^sort stopped: Lua error: .*boom"), LastLog())
            assert.are.same({ LastLog() }, addon.messages)
            assert.are.equal(1, #bags.errors)
            assert.is_truthy(bags.errors[1]:find("boom", 1, true))

            -- the stopped sort doesn't block the next one
            _G.C_Container.PickupContainerItem, bags.errors = pickup, {}
            Sort()
            assert.are.equal("330 331 -", bags:Show(0))
        end)
    end)

    describe("locked items", function()
        it("sorts around them and says how many stayed", function()
            Setup({
                slots = { [0] = 6 },
                fill = { [0] = { CARROT, BREAD, APPLE, false, { SLEEPING_BAG, 1, { locked = true } }, { RAG, 1, { locked = true } } } },
            })
            Sort()
            -- The sleeping bag belongs in slot 1. The rag is already in place, so it isn't counted.
            assert.are.equal("- 330 331 332 211527 370", bags:Show(0))
            assert.is_truthy(LastLog():find("; 1 locked items not moved", 1, true), LastLog())
            assert.are.equal(LastLog(), addon.messages[#addon.messages])
        end)

        it("are reported after a Clean Up click too, which is otherwise quiet", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, { APPLE, 1, { locked = true } } } } })
            bags:Click()
            bags:Run()
            assert.are.equal("331 330 -", bags:Show(0))
            assert.are.same({ "1 locked items not moved" }, addon.messages)

            bags.contents[0][2].locked = nil
            bags:Click()
            bags:Run()
            assert.are.equal("330 331 -", bags:Show(0))
            assert.are.equal(1, #addon.messages)
        end)
    end)

    describe("ignored bags", function()
        it("stay as they are", function()
            Setup({
                slots = { [0] = 3, [1] = 4, [2] = 3 }, ignored = { [1] = true },
                fill = { [0] = { CARROT }, [1] = { RAG, { APPLE, 2 }, false, { APPLE, 3 } }, [2] = { { APPLE, 4 }, false, BREAD } },
            })
            Sort()
            assert.are.equal("370 330x2 - 330x3", bags:Show(1))
            assert.are.equal("330x4 331 332", bags:Show(0))
            assert.are.equal("- - -", bags:Show(2))
        end)

        it("can be the backpack or the reagent bag", function()
            Setup({
                slots = { [0] = 3, [1] = 3, [R] = 3 }, ignored = { [0] = true, [R] = true },
                fill = { [0] = { RAG, APPLE }, [1] = { HERB, false, APPLE }, [R] = { ORE, HERB } },
            })
            Sort()
            assert.are.equal("370 330 -", bags:Show(0))
            assert.are.equal("330 390 -", bags:Show(1))
            assert.are.equal("391 390 -", bags:Show(R))
        end)

        it("leave nothing to sort when every bag is ignored", function()
            Setup({ slots = { [0] = 3 }, ignored = { [0] = true }, fill = { [0] = { BREAD, APPLE } } })
            addon.HandleBagsCommand("sort")
            assert.is_true(bags:Idle())
            assert.are.same({ "no bags to sort" }, addon.messages)
        end)
    end)

    describe("reagent and profession bags", function()
        it("take the reagents from the general bags, then merge and sort inside", function()
            Setup({
                slots = { [0] = 6, [R] = 4 },
                fill = { [0] = { { ORE, 5 }, APPLE, { HERB, 8 }, { ORE, 6 } }, [R] = { false, { ORE, 12 } } },
            })
            Sort()
            assert.are.equal("330 - - - - -", bags:Show(0))
            assert.are.equal("390x8 391x20 391x3 -", bags:Show(R))
        end)

        it("fill only the free slots, and a profession bag takes only its own kind", function()
            Setup({
                slots = { [0] = 5, [1] = 2, [R] = 1 }, families = { [1] = HERBS },
                defs = { [410] = { name = "Moss", family = HERBS }, [411] = { name = "Nettle", family = HERBS } },
                fill = { [0] = { ORE, 411, HERB, 410 } },
            })
            Sort()
            assert.are.equal("390 411", bags:Show(1)) -- the first two herbs, by name
            assert.are.equal("391", bags:Show(R))
            assert.are.equal("410 - - - -", bags:Show(0))
        end)

        it("take more than 12 items over several steps", function()
            Setup({ slots = { [0] = 20, [R] = 20 }, filler = { reagent = true }, fill = { [0] = Numbered(17, 1, -1) } })
            Sort()
            assert.are.equal(Text({}, 20), bags:Show(0))
            assert.are.equal(Text(Numbered(1, 17), 20), bags:Show(R))
            assert.are.equal(12, bags.perTick[1])
            assert.are.equal(5, bags.perTick[2])
            assert.are.equal(12, bags:MostPerTick())
        end)

        it("don't take camping items", function()
            Setup({
                slots = { [0] = 3, [R] = 3 },
                defs = { [SLEEPING_BAG] = { name = "Cozy Sleeping Bag", reagent = true } },
                fill = { [0] = { APPLE, SLEEPING_BAG } },
            })
            Sort()
            assert.are.equal("211527 330 -", bags:Show(0))
            assert.are.equal("- - -", bags:Show(R))
        end)

        for _, refusal in ipairs({ "cursor", "server" }) do
            it("don't loop when the bag refuses an item (" .. refusal .. ")", function()
                Setup({
                    slots = { [0] = 5, [R] = 3 }, refusal = refusal,
                    defs = { [420] = { name = "Bait", reagent = true, refused = true } },
                    fill = { [0] = { BREAD, 420, ORE, APPLE } },
                })
                local ticks = Sort()
                assert.are.equal("330 420 331 - -", bags:Show(0))
                assert.are.equal("391 - -", bags:Show(R))
                assert.is_true(bags.refusals >= 1 and bags.refusals <= 3, bags.refusals .. " refusals")
                assert.is_true(ticks < 20, ticks .. " ticks")
            end)
        end
    end)

    describe("a stack moved into a special bag", function()
        it("merges there, in a slot an earlier merge emptied", function()
            Setup({ slots = { [0] = 2, [R] = 2 }, fill = { [0] = { { ORE, 4 } }, [R] = { { ORE, 5 }, { ORE, 3 } } } })
            Sort()
            assert.are.equal("- -", bags:Show(0))
            assert.are.equal(ORE .. "x12 -", bags:Show(R))
        end)
    end)

    describe("an item that loads during a sort", function()
        -- 30 items in reverse order take several steps, so the late item loads in between.
        local function SortWith(late)
            local fill = Numbered(30, 1, -1)
            table.insert(fill, 3, { WATER, 5 })
            table.insert(fill, 20, { WATER, 4 })
            local water = { name = "Conjured Water", maxStack = 20, conjured = true }
            for k, v in pairs(late) do water[k] = v end
            Setup({ slots = { [0] = 36 }, defs = { [WATER] = water }, fill = { [0] = fill } })
            Sort()
            return bags:Show(0)
        end

        for name, late in pairs({ tooltip = { tooltipAt = 3 }, ["item data"] = { infoAt = 3, tooltipAt = 3 } }) do
            it("ends up where it belongs: " .. name, function()
                local expected = SortWith({})
                assert.is_truthy(expected:find(WATER .. "x9", 1, true))
                assert.are.equal(expected, SortWith(late))
            end)
        end
    end)

    describe("a client without a reagent bag", function()
        it("sorts its bags, reagents included", function()
            Setup({ slots = { [0] = 4, [4] = 3 }, noReagentBag = true, fill = { [0] = { { ORE, 5 }, BREAD }, [4] = { { ORE, 4 }, APPLE } } })
            Sort()
            assert.are.equal("330 331 391x9 -", bags:Show(0))
            assert.are.equal("- - -", bags:Show(4))
        end)

        it("deposits and sorts", function()
            Setup({ slots = { [0] = 4, [4] = 3 }, noReagentBag = true, saved = { depositReagents = true },
                fill = { [0] = { BREAD, { ORE, 5 } }, [4] = { { HERB, 4 }, APPLE } } })
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", fakebags.BANKER)
            bags:Click()
            bags:Run()
            assert.are.same({ [ORE] = 5, [HERB] = 4 }, bags.bank)
            assert.are.equal("330 331 - -", bags:Show(0))
            assert.are.equal("- - -", bags:Show(4))
        end)
    end)

    describe("combined bags", function()
        it("reads the client's layout across bags and rows", function()
            Setup({ slots = { [0] = 8, [1] = 5 }, combined = true, fill = { [0] = Numbered(8, 1, -1), [1] = Numbered(13, 9, -1) } })
            Sort()
            assert.are.equal("sort: general 13 slots (screen)", db.log[1])
            assert.are.equal(Text(Numbered(1, 8), 8), bags:Show(0))
            assert.are.equal(Text(Numbered(9, 13), 5), bags:Show(1))
        end)

        it("follows the order of the buttons on screen", function()
            Setup({ slots = { [0] = 3, [1] = 3 }, combined = true, fill = { [0] = Numbered(1, 3), [1] = Numbered(4, 4) } })
            for _, button in ipairs(bags.buttons) do button.top, button.left = -button.top, -button.left end
            Sort()
            assert.are.equal("- - 1004", bags:Show(0))
            assert.are.equal("1003 1002 1001", bags:Show(1))
        end)

        it("treats buttons whose tops differ by up to 2px as one row", function()
            Setup({ slots = { [0] = 4 }, combined = true, fill = { [0] = Numbered(4, 1, -1) } })
            for slot, top in ipairs({ 100, 100.5, 101, 102 }) do bags:Button(0, slot).top = top end
            Sort()
            assert.are.equal(Text(Numbered(1, 4), 4), bags:Show(0))
        end)

        it("reads a button more than 2px higher as its own row", function()
            Setup({ slots = { [0] = 4 }, combined = true, fill = { [0] = Numbered(1, 4) } })
            bags:Button(0, 3).top = bags:Button(0, 3).top + 3
            Sort()
            assert.are.equal("1002 1003 1001 1004", bags:Show(0))
        end)

        it("puts slots no button covers last, in slot order", function()
            Setup({ slots = { [0] = 6 }, combined = true, fill = { [0] = Numbered(5, 1, -1) } })
            bags:Button(0, 2).top = nil -- not placed on screen
            for i, button in ipairs(bags.buttons) do
                if button.slot == 1 then table.remove(bags.buttons, i) break end
            end
            Sort()
            assert.are.equal("sort: general 6 slots (screen, 2 slots appended)", db.log[1])
            assert.are.equal("1005 - 1001 1002 1003 1004", bags:Show(0))
        end)

        it("are opened by the sort command, which runs on the next frame", function()
            Setup({ slots = { [0] = 4 }, combined = true, closed = true, fill = { [0] = Numbered(4, 1, -1) } })
            addon.HandleBagsCommand("sort")
            assert.are.equal(1, bags.opened)
            assert.are.equal(0, #db.log)
            bags:Tick()
            assert.are.equal("sort: general 4 slots (screen)", db.log[1])
            bags:Run()
            assert.are.equal(Text(Numbered(1, 4), 4), bags:Show(0))
        end)

        it("drop a second sort or preview while waiting for them to open", function()
            Setup({ slots = { [0] = 4 }, combined = true, closed = true, fill = { [0] = Numbered(4, 1, -1) } })
            addon.HandleBagsCommand("sort")
            addon.HandleBagsCommand("sort")
            addon.HandleBagsCommand("preview")
            assert.are.same({}, addon.messages)
            bags:Run()
            assert.are.equal(1, bags.opened)
            assert.are.equal(1, #addon.messages)
            assert.is_truthy(addon.messages[1]:find("^sorted: "), addon.messages[1])
        end)
    end)

    describe("log", function()
        it("is trimmed to the newest 200 lines once it passes 250", function()
            Setup({ slots = { [0] = 1 } })
            for i = 1, 249 do db.log[i] = "old " .. i end
            bags.combat = true
            addon.HandleBagsCommand("sort") -- logs one line
            assert.are.equal(250, #db.log)
            assert.are.equal("old 1", db.log[1])
            addon.HandleBagsCommand("sort")
            assert.are.equal(200, #db.log)
            assert.are.equal("old 52", db.log[1])
            assert.are.equal("old 249", db.log[198])
            assert.are.equal("can't sort in combat", db.log[199])
            assert.are.equal("can't sort in combat", db.log[200])
        end)
    end)

    it("still starts on a client that raises an error for an unknown event", function()
        local New = fakebags.New
        finally(function() fakebags.New = New end)
        fakebags.New = function(opts)
            local fake = New(opts)
            local NewFrame = fake.NewFrame
            function fake:NewFrame(...)
                local frame = NewFrame(self, ...)
                local Register = frame.RegisterEvent
                function frame.RegisterEvent(f, event)
                    if event:find("^PLAYER_INTERACTION_MANAGER") then
                        error("Attempt to register unknown event " .. event)
                    end
                    Register(f, event)
                end
                return frame
            end
            return fake
        end
        Setup({ slots = { [0] = 4 } }) -- ends with PLAYER_LOGIN, which makes the Clean Up button
        assert.is_not_nil(bags.button)
        assert.are.same({}, bags.errors)
    end)

    it("leaves a spare profession bag out of an equipped one of its kind", function()
        -- A bag's family says what it holds.
        Setup({
            slots = { [0] = 2, [1] = 2 }, families = { [1] = HERBS },
            defs = { [420] = { name = "Spare Herb Bag", classID = 1, family = HERBS, refused = true } },
            fill = { [0] = { 420 } },
        })
        Sort()
        assert.are.equal("420 -", bags:Show(0))
        assert.are.equal(0, bags.drops)
    end)

    it("sorts without the equipment set and item family APIs", function()
        Setup({ slots = { [0] = 3 }, fill = { [0] = { SET_HELM, APPLE } } })
        _G.C_EquipmentSet = nil
        _G.C_Container.GetContainerItemEquipmentSetInfo = nil
        Sort()
        assert.is_truthy(LastLog():find("sorted", 1, true))
    end)

    describe("chat commands", function()
        before_each(function() Setup({ slots = { [0] = 1 } }) end)

        it("a group word flips that group's setting and says so", function()
            local was = db.junk
            addon.HandleBagsCommand("junk")
            assert.are.equal(not was, db.junk)
            addon.HandleBagsCommand("junk")
            assert.are.equal(was, db.junk)
            assert.are.equal(2, #addon.messages)
            assert.is_truthy(addon.messages[1]:find(": " .. addon.OnOff(not was), 1, true))
        end)

        it("debug logs the timing of each step that moved something", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } }, saved = { debug = true } })
            Sort()
            assert.is_truthy(LastLog():find("slowest step %d+%.%d ms, longest gap %d+ ms"))
            local steps = 0
            for _, line in ipairs(db.log) do
                if line:find("step %d+ %(pass %d+%): %d+ moves") then steps = steps + 1 end
            end
            assert.is_true(steps > 0)
        end)

        it("debug flips debug output", function()
            addon.HandleBagsCommand("debug")
            assert.is_true(db.debug)
            assert.are.same({ "debug " .. addon.OnOff(true) }, addon.messages)
        end)

        it("log prints the saved lines, or says it is empty", function()
            addon.HandleBagsCommand("log")
            assert.are.same({ "log is empty" }, addon.messages)
            db.log[1], db.log[2] = "one", "two"
            addon.HandleBagsCommand("log")
            assert.are.same({ "log is empty", "one", "two" }, addon.messages)
        end)

        it("an unknown word is named before the help, help itself is not", function()
            addon.HandleBagsCommand("bogus")
            assert.are.equal("unknown command 'bogus'", addon.messages[1])
            local lines = #addon.messages
            addon.HandleBagsCommand("help")
            assert.are.equal(lines + lines - 1, #addon.messages)
        end)
    end)

    describe("probe", function()
        it("lists each missing API, then how many, in chat and the log", function()
            Setup({ slots = { [0] = 1 }, bankTabs = {} })
            addon.HandleBagsCommand("probe")
            local want = { "MISSING ContainerFrameCombinedBags", "MISSING ContainerFrameSettingsManager",
                "probe on interface 120000: 2 of 42 missing" }
            assert.are.same(want, addon.messages)
            assert.are.same(want, db.log)
        end)

        it("reports only the count when nothing is missing", function()
            Setup({ slots = { [0] = 1 }, combined = true, bankTabs = {} })
            addon.HandleBagsCommand("probe")
            assert.are.same({ "probe on interface 120000: 0 of 42 missing" }, addon.messages)
        end)
    end)

    describe("closed combined bags", function()
        local opened, saved
        before_each(function()
            saved = helpers.SaveGlobals({ "OpenAllBags" })
            opened = 0
            Setup({ slots = { [0] = 2 }, fill = { [0] = { BREAD, APPLE } } })
            _G.ContainerFrameSettingsManager = { IsUsingCombinedBags = function() return true end }
            _G.ContainerFrameCombinedBags = { IsShown = function() return opened > 0 end }
            _G.OpenAllBags = function() opened = opened + 1 end
        end)
        after_each(function() saved() end)

        it("aren't opened by sort or preview in combat", function()
            _G.InCombatLockdown = function() return true end
            addon.HandleBagsCommand("sort")
            addon.HandleBagsCommand("preview")
            assert.are.equal(0, opened)
            assert.are.same({ "can't open your bags in combat", "can't open your bags in combat" }, addon.messages)
        end)

        it("can be opened again after opening them failed once", function()
            local open = _G.OpenAllBags
            _G.OpenAllBags = function() error("boom") end
            assert.is_false(pcall(addon.HandleBagsCommand, "sort"))
            _G.OpenAllBags = open
            addon.HandleBagsCommand("sort")
            assert.are.equal(1, opened)
        end)
    end)

    describe("bank deposit", function()
        local function AtBank(opts)
            opts.slots = { [0] = 5, [R] = 3 }
            opts.saved = opts.saved or { depositReagents = true }
            opts.fill = { [0] = { BREAD, { ORE, 5 }, { HERB, 2, { locked = true } }, APPLE }, [R] = { { ORE, 7 } } }
            Setup(opts)
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", fakebags.BANKER)
        end

        it("sends the unlocked reagents, then sorts", function()
            AtBank({})
            bags:Click()
            assert.are.equal(0, bags.drops)
            bags:Run()
            assert.are.same({ [ORE] = 12 }, bags.bank)
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
            assert.are.equal("- - -", bags:Show(R))
        end)

        it("sorts after 2 seconds when no bag event comes", function()
            AtBank({ noEvents = true })
            bags:Click()
            for _ = 1, 39 do bags:Tick() end
            assert.are.equal(0, #db.log)
            bags:Run()
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
        end)

        it("waits for every deposit to land, not just the first", function()
            AtBank({})
            bags:Click()
            bags.pending[2].at = bags.tick + 10
            for _ = 1, 9 do bags:Tick() end
            assert.are.equal(0, #db.log)
            bags:Run()
            assert.are.same({ [ORE] = 12 }, bags.bank)
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
        end)

        it("sorts when the last slot unlocks after the last bag event", function()
            AtBank({ noEvents = true })
            bags:Click()
            bags:Fire("ITEM_LOCK_CHANGED") -- the slots locking: not a sign that anything landed
            assert.are.equal(0, #db.log)
            bags:Fire("BAG_UPDATE_DELAYED")
            assert.are.equal(0, #db.log)
            bags:Tick()
            assert.are.equal(0, bags.drops)
            bags:Fire("ITEM_LOCK_CHANGED")
            for _ = 1, 20 do bags:Tick() end -- well before the 2 second limit
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
        end)

        it("sorts after 2 seconds when a deposit stays locked", function()
            AtBank({})
            bags:Click()
            bags.pending[2].at = math.huge
            for _ = 1, 39 do bags:Tick() end
            assert.are.equal(0, #db.log)
            for _ = 1, 40 do bags:Tick() end
            assert.is_true(#db.log > 0)
        end)

        it("a second click while the deposits land doesn't start another sort", function()
            AtBank({ noEvents = true })
            bags:Click()
            bags:Click()
            for _ = 1, 39 do bags:Tick() end
            assert.are.equal(0, #db.log)
            bags:Run()
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
        end)

        it("stop cancels the sort waiting for the deposits", function()
            AtBank({ noEvents = true })
            bags:Click()
            addon.HandleBagsCommand("stop")
            for _ = 1, 60 do bags:Tick() end
            assert.are.equal(0, #db.log)
            assert.are.equal(0, bags.drops)
        end)

        it("leaves the reagents of an ignored bag", function()
            Setup({ slots = { [0] = 2, [1] = 2 }, ignored = { [1] = true }, saved = { depositReagents = true },
                fill = { [0] = { { ORE, 5 } }, [1] = { { ORE, 4 } } } })
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", fakebags.BANKER)
            bags:Click()
            bags:Run()
            assert.are.same({ [ORE] = 5 }, bags.bank)
            assert.are.equal("391x4 -", bags:Show(1))
        end)

        it("sorts at once when every reagent is locked", function()
            Setup({ slots = { [0] = 3 }, saved = { depositReagents = true },
                fill = { [0] = { BREAD, { HERB, 2, { locked = true } }, APPLE } } })
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", fakebags.BANKER)
            bags:Click()
            bags:Tick()
            assert.are.equal(1, bags.drops)
            bags:Run()
            assert.are.same({}, bags.bank)
        end)

        it("only runs with the setting on and the bank open", function()
            AtBank({ saved = {} })
            bags:Click()
            bags:Run()
            assert.are.same({}, bags.bank)

            AtBank({})
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", fakebags.BANKER)
            bags:Click()
            bags:Run()
            assert.are.same({}, bags.bank)
            assert.are.equal("330 331 390x2 - -", bags:Show(0))
        end)
    end)

    describe("merging across bags", function()
        it("tops up a full reagent bag from the general bags", function()
            Setup({ slots = { [0] = 3, [R] = 1 }, fill = { [0] = { { ORE, 15 } }, [R] = { { ORE, 12 } } } })
            Sort()
            assert.are.equal("391x20", bags:Show(R))
            assert.are.equal("391x7 - -", bags:Show(0))
        end)
    end)

    describe("bank", function()
        local LOW, MID, HIGH = 501, 502, 503
        local T1, T2, W1 = 6, 7, 15
        local defs = {}
        for id, level in pairs({ [LOW] = 10, [MID] = 20, [HIGH] = 30 }) do
            defs[id] = { name = "Gear " .. id, classID = ARMOR, equipLoc = "INVTYPE_HEAD", minLevel = level }
        end

        -- fill and more: the bank's and bags' contents, and other options
        local function AtBank(fill, more, bankType)
            local opts = { slots = { [0] = 4, [T1] = 4, [T2] = 4, [W1] = 4 }, defs = defs, fill = fill,
                bankTabs = { [0] = { T1, T2 }, [2] = { W1 } } }
            for k, v in pairs(more or {}) do opts[k] = v end
            Setup(opts)
            bags:OpenBank(bankType)
        end

        local function ClickBank() Sort(function() bags:ClickBank() end) end

        it("sorts gear by level, each tab within itself, and leaves the bags alone", function()
            AtBank({ [0] = { CARROT, APPLE }, [T1] = { HIGH, RAG, LOW }, [T2] = { MID, BREAD, LOW }, [W1] = { HIGH, LOW } })
            ClickBank()
            assert.are.equal("501 503 - 370", bags:Show(T1))
            assert.are.equal("331 501 502 -", bags:Show(T2))
            assert.are.equal("503 501 - -", bags:Show(W1))
            assert.are.equal("332 330 - -", bags:Show(0))
            assert.are.equal(0, bags.blizzardBankSorts)
        end)

        it("sorts the warband bank when that is on screen", function()
            AtBank({ [T1] = { HIGH, LOW }, [W1] = { HIGH, LOW } }, nil, 2)
            ClickBank()
            assert.are.equal("503 501 - -", bags:Show(T1))
            assert.are.equal("501 503 - -", bags:Show(W1))
        end)

        it("sorts a bank of bags as one grid, with profession bags alone", function()
            AtBank({ [T1] = { HIGH, MID }, [T2] = { LOW, { HERB, 3 } }, [8] = { false, { HERB, 2 } } },
                { bankGrid = true, slots = { [0] = 4, [T1] = 2, [T2] = 3, [8] = 2 }, families = { [8] = HERBS },
                    bankTabs = { [0] = { T1, T2, 8 } } })
            ClickBank()
            assert.are.equal("501 502", bags:Show(T1))
            assert.are.equal("503 - -", bags:Show(T2))
            assert.are.equal("390x5 -", bags:Show(8))
        end)

        it("leaves ignored tabs alone, their stacks too", function()
            AtBank({ [0] = { { APPLE, 3 } }, [T1] = { HIGH, LOW, { APPLE, 5 } }, [T2] = { HIGH, LOW } },
                { bankIgnored = { [T1] = true } })
            ClickBank()
            assert.are.equal("503 501 330x5 -", bags:Show(T1))
            assert.are.equal("501 503 - -", bags:Show(T2))
            assert.are.equal("330x3 - - -", bags:Show(0))
        end)

        it("takes partial stacks from the bags and later tabs, with either button", function()
            for _, click in ipairs({ "Click", "ClickBank" }) do
                AtBank({ [0] = { { APPLE, 20 }, { APPLE, 8 }, { BREAD, 4 } }, [T1] = { { APPLE, 15 } }, [T2] = { CARROT } })
                bags[click](bags)
                bags:Run()
                assert.are.equal("330x20 - - -", bags:Show(T1))
                assert.are.equal("332 - - -", bags:Show(T2))
                assert.are.equal("330x20 330x3 331x4 -", bags:Show(0))
            end
            AtBank({ [T1] = { { APPLE, 5 } }, [T2] = { { APPLE, 6 } } })
            ClickBank()
            assert.are.equal("330x11 - - -", bags:Show(T1))
            assert.are.equal("- - - -", bags:Show(T2))
        end)

        it("doesn't sort the bank or merge its tabs from the bags' button", function()
            AtBank({ [0] = { BREAD, APPLE }, [T1] = { HIGH, LOW, { CARROT, 5 } }, [T2] = { { CARROT, 5 } } })
            Sort()
            assert.are.equal("330 331 - -", bags:Show(0))
            assert.are.equal("503 501 332x5 -", bags:Show(T1))
            assert.are.equal("332x5 - - -", bags:Show(T2))
        end)

        it("keeps stacks apart with the setting off, or when the item isn't allowed", function()
            for _, more in ipairs({ { saved = { mergeBank = false } }, { bankRefuses = { [APPLE] = true } },
                { refundable = { [APPLE] = true } } }) do
                AtBank({ [0] = { { APPLE, 8 } }, [T1] = { { APPLE, 5 } } }, more)
                ClickBank()
                bags:Click()
                bags:Run()
                assert.are.equal("330x5 - - -", bags:Show(T1))
                assert.are.equal("330x8 - - -", bags:Show(0))
            end
        end)

        it("gives up on stacks that won't merge, and leaves them where they were", function()
            local more = { defs = { [430] = { name = "Odd", maxStack = 20, noMerge = true } } }
            AtBank({ [0] = { { 430, 8 } }, [T1] = { { 430, 5 } } }, more)
            ClickBank()
            assert.is_truthy(LastLog():find("^sorted: 1 moves, 1 merges"), LastLog())
            assert.are.equal("430x5 - - -", bags:Show(T1))
            assert.are.equal("430x8 - - -", bags:Show(0))
        end)

        it("merges bank tabs into each other with the setting off", function()
            AtBank({ [T1] = { { APPLE, 5 } }, [T2] = { { APPLE, 6 } } }, { saved = { mergeBank = false } })
            ClickBank()
            assert.are.equal("330x11 - - -", bags:Show(T1))
            assert.are.equal("- - - -", bags:Show(T2))
        end)

        it("tops up a full profession bag in the bank from its plain bags", function()
            AtBank({ [T1] = { { HERB, 15 } }, [8] = { { HERB, 12 } } }, { bankGrid = true,
                slots = { [0] = 4, [T1] = 2, [8] = 1 }, families = { [8] = HERBS }, bankTabs = { [0] = { T1, 8 } } })
            ClickBank()
            assert.are.equal("390x20", bags:Show(8))
            assert.are.equal("390x7 -", bags:Show(T1))
        end)

        it("leaves ignored bags out of the merging", function()
            AtBank({ [0] = { { APPLE, 3 } }, [T1] = { { APPLE, 5 } } }, { ignored = { [0] = true } })
            ClickBank()
            assert.are.equal("330x5 - - -", bags:Show(T1))
            assert.are.equal("330x3 - - -", bags:Show(0))
        end)

        it("stays out of a bank whose API is missing or incomplete", function()
            for _, name in ipairs({ "CanUseBank", "FetchPurchasedBankTabData", "IsItemAllowedInBankType", "all" }) do
                AtBank({ [0] = { BREAD, { APPLE, 3 } }, [T1] = { { APPLE, 5 } } })
                if name == "all" then _G.C_Bank, _G.BankPanel = nil, nil else _G.C_Bank[name] = nil end
                Sort()
                assert.are.equal("330x3 331 - -", bags:Show(0))
                assert.are.equal("330x5 - - -", bags:Show(T1))
                addon.HandleBagsCommand("bank")
                assert.are.equal("open your bank first", LastLog())
            end
        end)

        it("stops when a warband-only bank closes", function()
            AtBank({ [W1] = { HIGH, MID, LOW } }, nil, 2)
            bags:ClickBank()
            bags:Tick()
            bags.bankType = nil
            bags:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", fakebags.ACCOUNT_BANKER)
            assert.is_true(bags:Idle())
            assert.is_truthy(LastLog():find("^sort stopped: the bank was closed"), LastLog())
        end)

        it("closing it before the first step stops a bank sort", function()
            AtBank({ [T1] = { HIGH, LOW } })
            bags:ClickBank()
            bags:CloseBank()
            assert.is_true(bags:Idle())
            assert.is_truthy(LastLog():find("^sort stopped: the bank was closed"), LastLog())
        end)

        it("the command waits its turn while a sort waits for a deposit", function()
            AtBank({ [0] = { BREAD, { HERB, 5 }, APPLE }, [T1] = { HIGH, LOW } }, { saved = { depositReagents = true } })
            bags:Click()
            addon.HandleBagsCommand("bank")
            assert.are.equal("already sorting", LastLog())
            bags:Run()
            assert.are.equal("330 331 - -", bags:Show(0))
            assert.are.equal("503 501 - -", bags:Show(T1))
        end)

        it("names the Shift-click in the tooltip only while the setting is on", function()
            AtBank({})
            local lines = {}
            _G.GameTooltip = { AddLine = function(_, text) lines[#lines + 1] = text end, Show = function() end }
            bags.bankButton.scripts.OnEnter(bags.bankButton)
            addon.Bags.Set("bank", false)
            bags.bankButton.scripts.OnEnter(bags.bankButton)
            assert.are.same({ "Espi Utils: Shift-click for Blizzard sort" }, lines)
        end)

        it("closing it stops a bank sort", function()
            AtBank({ [T1] = { HIGH, MID, LOW } })
            bags:ClickBank()
            bags:Tick()
            bags:CloseBank()
            assert.is_true(bags:Idle())
            assert.is_truthy(LastLog():find("^sort stopped: the bank was closed"), LastLog())
        end)

        it("closing it lets a bag sort finish", function()
            AtBank({ [0] = { BREAD, { APPLE, 3 } }, [T1] = { { APPLE, 5 } } })
            local before = bags:Totals()
            bags:Click()
            bags:Tick()
            bags:CloseBank()
            bags:Run()
            assert.are.same(before, bags:Totals())
            assert.are.equal("330x8 - - -", bags:Show(T1))
            assert.are.equal("331 - - -", bags:Show(0))
            assert.is_truthy(LastLog():find("^sorted: "), LastLog())
        end)

        it("runs Blizzard's sort on Shift-click or with the setting off", function()
            AtBank({ [T1] = { HIGH, LOW } })
            bags.shift = true
            bags:ClickBank()
            bags.shift = false
            addon.Bags.Set("bank", false)
            bags:ClickBank()
            assert.are.equal(2, bags.blizzardBankSorts)
            assert.is_true(bags:Idle())
        end)

        it("sorts with the command, which needs the bank open", function()
            AtBank({ [T1] = { HIGH, LOW } })
            addon.HandleBagsCommand("bank")
            bags:Run()
            assert.are.equal("501 503 - -", bags:Show(T1))
            bags:CloseBank()
            addon.HandleBagsCommand("bank")
            assert.are.equal("open your bank first", LastLog())
        end)
    end)

    describe("Clean Up button", function()
        it("runs Blizzard's sort on Shift-click or when turned off", function()
            Setup({ slots = { [0] = 3 }, fill = { [0] = { BREAD, APPLE } } })
            bags.shift = true
            bags:Click()
            bags.shift = false
            addon.HandleBagsCommand("off")
            bags:Click()
            assert.are.equal(2, bags.blizzardSorts)
            assert.is_true(bags:Idle())
            addon.HandleBagsCommand("on")
            bags:Click()
            bags:Run()
            assert.are.equal(2, bags.blizzardSorts)
            assert.are.equal("330 331 -", bags:Show(0))
        end)

        it("is reported when the client has none", function()
            Setup({ slots = { [0] = 3 }, noButton = true })
            assert.are.same({ "Clean Up button not found, use /espiutils bags sort" }, addon.messages)
        end)
    end)

    describe("changes from outside during a sort", function()
        it("are picked up and sorted in", function()
            Setup({ slots = { [0] = 45 }, fill = { [0] = Numbered(40, 1, -1) } })
            addon.HandleBagsCommand("sort")
            bags:Tick()
            assert.are.equal(12, bags.drops)
            -- Slots 13 to 28 are still untouched: one item turns into another, one is used up,
            -- and a new one lands in a free slot.
            assert.are.equal(FILLER + 21, bags.contents[0][20].id)
            bags:Put(0, 20, SLEEPING_BAG)
            bags:Put(0, 22)
            bags:Put(0, 43, RAG)
            bags:Run()
            local want = { SLEEPING_BAG }
            for i = 1, 40 do
                if i ~= 21 and i ~= 19 then want[#want + 1] = FILLER + i end
            end
            want[45] = RAG
            assert.are.equal(Text(want, 45), bags:Show(0))
            assert.is_truthy(LastLog():find("^sorted: "), LastLog())
            assert.is_true(bags:MostPerTick() <= 12)
        end)

        -- Sorts to the end, putting id in the slot as the first move sent lands.
        local function SortWithLoot(slot, id, count)
            addon.HandleBagsCommand("sort")
            local waiting = true
            bags:Run(function()
                local op = bags.pending[1]
                if not (waiting and op) then return end
                waiting = false
                local land = op.land
                op.land = function()
                    land()
                    assert.is_nil(bags.contents[0][slot]) -- the move emptied it
                    bags:Put(0, slot, id, count)
                end
            end)
            assert.is_false(waiting)
        end

        it("sort in an item that lands in a slot a swap just emptied", function()
            for id, want in pairs({ [APPLE] = "330 331 332 - - - - -", [RAG] = "331 332 - - - - - 370" }) do
                Setup({ slots = { [0] = 8 }, fill = { [0] = { false, false, false, BREAD, CARROT } } })
                SortWithLoot(4, id)
                assert.are.equal(want, bags:Show(0))
            end
        end)

        it("merge a stack that lands in the slot a merge just emptied", function()
            Setup({ slots = { [0] = 4 }, fill = { [0] = { { APPLE, 5 }, { APPLE, 5 } } } })
            SortWithLoot(2, APPLE, 3)
            assert.are.equal("330x13 - - -", bags:Show(0))
        end)
    end)

    describe("item data that never loads", function()
        it("doesn't keep the sort running", function()
            Setup({
                slots = { [0] = 6 },
                defs = { [430] = { name = "Mystery", infoAt = math.huge, tooltipAt = math.huge } },
                fill = { [0] = { CARROT, 430, BREAD, APPLE } },
            })
            local ticks = Sort()
            -- Where the unknown item goes is not the point; the rest must be in order.
            assert.are.equal("330 331 332", (bags:Show(0):gsub("430", ""):gsub("%-", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")))
            assert.is_true(ticks < 200, ticks .. " ticks")
        end)

        it("sorts an item without its tooltip as not conjured", function()
            Setup({
                slots = { [0] = 4 },
                defs = { [WATER] = { name = "Conjured Water", conjured = true, tooltipAt = math.huge } },
                fill = { [0] = { WATER, false, APPLE } },
            })
            Sort()
            assert.are.equal("330 360 - -", bags:Show(0))
        end)
    end)

    describe("saved settings", function()
        local KEYS = { "enabled", "bank", "mergeBank", "depositReagents", "hearthFirst", "camping", "tools", "setGear",
            "toyGear", "heirloom", "conjured", "splitBound", "junk", "questItems", "debug" }
        local OFF = { depositReagents = true, hearthFirst = true, debug = true } -- off by default

        it("go back to the default when they aren't true or false", function()
            for _, bad in ipairs({ "yes", 0, {} }) do
                local saved = {}
                for _, key in ipairs(KEYS) do saved[key] = bad end
                Setup({ slots = { [0] = 1 }, saved = saved })
                assert.are.equal(saved, db)
                for _, key in ipairs(KEYS) do assert.are.equal(not OFF[key], db[key], key) end
            end
        end)

        it("come out unchanged when good", function()
            local function Good()
                local saved = { order = { top = { 12, 11, 10, 9 }, bottom = { 1, 2, 3, 4, 5, 6, 7, 8 } },
                    log = { "one", "two" } }
                for _, key in ipairs(KEYS) do saved[key] = OFF[key] or false end -- none at its default
                return saved
            end
            local saved = Good()
            local log = saved.log
            Setup({ slots = { [0] = 1 }, saved = saved })
            assert.are.same(Good(), db)
            assert.are.equal(log, db.log)
        end)

        it("lose the log lines that aren't text, also past a hole", function()
            local log = { "one", 2, {}, "two", false, [9] = "three", [12] = true }
            Setup({ slots = { [0] = 1 }, saved = { log = log } })
            assert.are.equal(log, db.log)
            assert.are.same({ "one", "two", "three" }, log)
            addon.HandleBagsCommand("log")
        end)
    end)

    describe("saved group order", function()
        local DEFAULT = { top = { 1, 2, 3, 4, 5, 6, 7, 8, 12 }, bottom = { 9, 10, 11 } }

        local function Order(saved)
            Setup({ slots = { [0] = 1 }, saved = saved })
            return db.order
        end

        it("starts as the default", function()
            assert.are.same(DEFAULT, Order({}))
        end)

        it("is kept when complete", function()
            local function Mine() return { top = { 12, 11, 10, 9 }, bottom = { 1, 2, 3, 4, 5, 6, 7, 8 } } end
            assert.are.same(Mine(), Order({ order = Mine() }))
        end)

        local INVALID = {
            ["not a table"] = "top",
            ["a missing side"] = { top = { 1, 2 } },
            ["a side that isn't a list"] = { top = { 1, 2 }, bottom = 9 },
            ["an unknown group"] = { top = { 1, 99 }, bottom = {} },
            ["a group that isn't a number"] = { top = { "1" }, bottom = {} },
            ["a repeated group"] = { top = { 1, 2 }, bottom = { 2 } },
            ["a hole"] = { top = { 1, 2, [5] = 3 }, bottom = {} },
            ["a stray key"] = { top = { 1, 2, x = 3 }, bottom = {} },
        }
        for name, order in pairs(INVALID) do
            it("is rebuilt when it has " .. name, function()
                assert.are.same(DEFAULT, Order({ order = order }))
            end)
        end

        it("gets missing groups at the end of the top", function()
            assert.are.same({ top = { 3, 1, 2, 4, 6, 7, 8, 12 }, bottom = { 11, 5, 10, 9 } },
                Order({ order = { top = { 3, 1 }, bottom = { 11, 5, 10, 9 } } }))
        end)

        it("from before the bottom list puts everything on top with pinBound off", function()
            assert.are.same({ top = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }, bottom = {} }, Order({ pinBound = false }))
            assert.is_nil(db.pinBound)
            assert.are.same(DEFAULT, Order({ pinBound = true }))
        end)

        it("moves Quest Items after Junk for the old questToJunk setting", function()
            assert.are.same({ top = { 1, 2, 3, 4, 5, 6, 7, 8 }, bottom = { 9, 10, 12, 11 } }, Order({ questToJunk = true }))
            assert.is_nil(db.questToJunk)
            -- an order saved before Quest Items had a group
            assert.are.same({ top = { 10, 12, 1, 2, 3, 4, 5, 6, 7, 8 }, bottom = { 9, 11 } },
                Order({ questToJunk = true, order = { top = { 10, 1, 2, 3, 4, 5, 6, 7, 8 }, bottom = { 9, 11 } } }))
            assert.are.same(DEFAULT, Order({ questToJunk = false }))
            -- a complete order already says where Quest Items go
            assert.are.same({ top = { 12, 1, 2, 3, 4, 5, 6, 7, 8 }, bottom = { 9, 10, 11 } },
                Order({ questToJunk = true, order = { top = { 12, 1, 2, 3, 4, 5, 6, 7, 8 }, bottom = { 9, 10, 11 } } }))
        end)

        it("goes back to the default with the settings", function()
            Order({ junk = false, order = { top = { 12 }, bottom = {} } })
            addon.Bags.ResetDefaults()
            assert.are.same(DEFAULT, db.order)
            assert.is_true(db.junk)
        end)
    end)
end)
