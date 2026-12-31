-- Specs for the craft list line in item tooltips (MaterialsTooltip.lua), through the real
-- Materials files with the WoW APIs stubbed. Run with: busted spec/materials_tooltip_spec.lua

local helpers = require("helpers")

local BASIC = helpers.REAGENT_TYPE.Basic
local ITEM = 0 -- Enum.TooltipDataType.Item
local BOLT, THREAD, THREAD2, DUST = 10, 20, 21, 30
local TAILORING, ENCHANTING = 7, 8

local restore

local function Slot(qty, ...)
    local reagents = {}
    for i, id in ipairs({ ... }) do reagents[i] = { itemID = id } end
    return { reagents = reagents, quantityRequired = qty, reagentType = BASIC }
end

-- opts: slots (recipeID -> reagentSlotSchematics; a recipe without any can't be read), counts
-- (itemID -> count), settings (overrides for the materials db; its list defaults to 4 x recipe 1),
-- noAPI ("TooltipDataProcessor" or "Enum"), isSecret (replaces issecretvalue).
-- Returns a table with the addon, db, counts, slots, events and timer; profession, what the open
-- window reports (nil: closed); reads, the number of schematic reads; and Line(itemID).
local function Setup(opts)
    opts = opts or {}
    restore = helpers.SaveGlobals({ "TooltipDataProcessor", "issecretvalue", "geterrorhandler",
        (unpack or rawget(table, "unpack"))(helpers.CRAFTING_GLOBALS) })
    local t = { reads = 0, counts = opts.counts or {}, errors = {}, hooks = {},
        slots = opts.slots or { [1] = { Slot(3, THREAD, THREAD2) } },
        events = helpers.FakeEvents(), timer = helpers.FakeTimer() }
    helpers.FakeCrafting({
        timer = t.timer, counts = t.counts, CreateFrame = t.events.CreateFrame,
        tradeSkill = {
            GetAllRecipeIDs = function() return {} end,
            GetRecipeInfo = function(id) return { name = "Recipe " .. id, learned = true } end,
            GetRecipeSchematic = function(id)
                t.reads = t.reads + 1
                if t.broken then error("broken") end
                return t.slots[id] and { outputItemID = 100 + id, reagentSlotSchematics = t.slots[id] }
            end,
            GetBaseProfessionInfo = function() return { professionID = t.profession or 0 } end,
        },
    })
    _G.issecretvalue = opts.isSecret
    _G.geterrorhandler = function() return function(err) t.errors[#t.errors + 1] = err end end
    _G.Enum.TooltipDataType = opts.noAPI ~= "Enum" and { Item = ITEM } or nil
    _G.TooltipDataProcessor = opts.noAPI ~= "TooltipDataProcessor" and {
        AddTooltipPostCall = function(kind, fn) t.hooks[#t.hooks + 1] = { kind = kind, fn = fn } end,
    } or nil

    t.addon = helpers.FakeAddon()
    helpers.LoadMaterials(t.addon)
    t.db = { list = { { recipeID = 1, count = 4, name = "Robe" } } }
    for k, v in pairs(opts.settings or {}) do t.db[k] = v end
    t.addon.InitializeMaterials(t.db)

    -- The line added to a tooltip for data, or nil. forbidden: the tooltip is off limits.
    function t.Draw(data, forbidden)
        local lines = {}
        t.hooks[1].fn({
            IsForbidden = function() return forbidden or false end,
            AddLine = function(_, text)
                assert(not forbidden, "touched a forbidden tooltip")
                lines[#lines + 1] = text
            end,
        }, data)
        assert.is_true(#lines <= 1)
        return lines[1]
    end
    function t.Line(itemID) return t.Draw({ id = itemID }) end
    return t
end

describe("Materials tooltip line", function()
    after_each(function()
        if restore then restore() end
        restore = nil
    end)

    describe("text", function()
        it("shows need and have while something is short", function()
            local t = Setup({ counts = { [THREAD] = 5 } })
            assert.equals(ITEM, t.hooks[1].kind)
            assert.equals("Craft list: need 12, have 5", t.Line(THREAD))
        end)

        it("says have all when nothing is short", function()
            assert.equals("Craft list: need 12, have all", Setup({ counts = { [THREAD] = 12 } }).Line(THREAD))
        end)

        it("adds nothing to other items", function()
            assert.is_nil(Setup().Line(DUST))
        end)

        it("shows on every quality rank, counting them together", function()
            local t = Setup({ counts = { [THREAD] = 2, [THREAD2] = 3 } })
            assert.equals("Craft list: need 12, have 5", t.Line(THREAD))
            assert.equals("Craft list: need 12, have 5", t.Line(THREAD2))
        end)

        it("prefers an item's own row over one it is only a rank of", function()
            local t = Setup({
                slots = { [1] = { Slot(3, THREAD, THREAD2) }, [2] = { Slot(1, THREAD2) } },
                settings = { list = { { recipeID = 1, count = 4 }, { recipeID = 2, count = 1 } } },
            })
            assert.equals("Craft list: need 1, have 0", t.Line(THREAD2))
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
        end)
    end)

    describe("skipped tooltips", function()
        it("leaves forbidden tooltips and missing data alone", function()
            local t = Setup()
            assert.is_nil(t.Draw({ id = THREAD }, true))
            assert.is_nil(t.Draw(nil))
            assert.is_nil(t.Draw({}))
            assert.equals(0, t.reads)
        end)

        it("leaves secret data and secret item IDs alone", function()
            local secretData = setmetatable({}, { __index = function() error("read a secret") end })
            local t = Setup({ isSecret = function(value) return value == secretData or value == THREAD end })
            assert.is_nil(t.Draw(secretData))
            assert.is_nil(t.Line(THREAD))
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD2))
        end)
    end)

    describe("switches", function()
        it("reads nothing while the craft list is empty", function()
            local t = Setup({ settings = { list = {} } })
            assert.is_nil(t.Line(THREAD))
            assert.equals(0, t.reads)
        end)

        it("is on by default, and a saved value that isn't a boolean is reset", function()
            assert.is_true(Setup().db.tooltip)
            restore()
            assert.is_true(Setup({ settings = { tooltip = "no" } }).db.tooltip)
        end)

        it("Set turns the line off and on", function()
            local t = Setup()
            t.addon.Materials.Set("tooltip", false)
            assert.is_nil(t.Line(THREAD))
            assert.equals(0, t.reads)
            t.addon.Materials.Set("tooltip", true)
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
        end)

        it("mats tooltip toggles it and says so", function()
            local t = Setup()
            t.addon.HandleMaterialsCommand("tooltip", "")
            assert.is_false(t.db.tooltip)
            t.addon.HandleMaterialsCommand("tooltip", "")
            assert.is_true(t.db.tooltip)
            assert.same({ "craft list line in item tooltips off.", "craft list line in item tooltips on." },
                t.addon.messages)
        end)

        it("shows no line while the module is off, and fresh numbers once it is back on", function()
            local t = Setup()
            t.Line(THREAD)
            t.addon.Materials.SetEnabled(false)
            assert.is_nil(t.Line(THREAD))
            t.counts[THREAD] = 5
            t.addon.Materials.SetEnabled(true)
            assert.equals("Craft list: need 12, have 5", t.Line(THREAD))
            assert.equals(1, #t.hooks)
        end)
    end)

    describe("cache", function()
        it("computes once for many tooltips, other items included", function()
            local t = Setup()
            t.Line(DUST)
            t.Line(THREAD)
            t.Line(THREAD2)
            assert.equals(1, t.reads)
        end)

        for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED",
            "PLAYERREAGENTBANKSLOTS_CHANGED", "TRADE_SKILL_LIST_UPDATE" }) do
            it("counts again after " .. event, function()
                local t = Setup()
                t.Line(THREAD)
                t.counts[THREAD] = 5
                t.events.Fire(event)
                assert.equals("Craft list: need 12, have 5", t.Line(THREAD))
            end)
        end

        for _, event in ipairs({ "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_ENABLED" }) do
            it("keeps the numbers after " .. event .. ", which changes none", function()
                local t = Setup()
                t.Line(THREAD)
                t.events.Fire(event)
                t.Line(THREAD)
                assert.equals(1, t.reads)
            end)
        end

        it("drops the numbers when a material setting changes", function()
            local t = Setup()
            t.Line(THREAD)
            t.addon.Materials.Set("countBank", false)
            t.Line(THREAD)
            assert.equals(2, t.reads)
        end)

        it("drops the line when the list is cleared, and has new numbers for a new list", function()
            local t = Setup()
            t.Line(THREAD)
            t.addon.HandleMaterialsCommand("clear", "")
            assert.is_nil(t.Line(THREAD))
            t.db.list[1] = { recipeID = 1, count = 1 }
            assert.equals("Craft list: need 3, have 0", t.Line(THREAD))
        end)

        it("tries unreadable recipes again after a while, not on every tooltip", function()
            local t = Setup({ slots = {} })
            assert.is_nil(t.Line(THREAD))
            assert.is_nil(t.Line(THREAD))
            assert.equals(1, t.reads)
            t.slots[1] = { Slot(3, THREAD) }
            t.timer.Flush()
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
            assert.equals(0, t.timer.pending())
        end)

        it("tries again when a reagent slot had no item yet", function()
            local t = Setup({ slots = { [1] = { Slot(3, THREAD), Slot(1) } } })
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
            t.slots[1][2] = Slot(1, DUST)
            t.timer.Flush()
            assert.equals("Craft list: need 4, have 0", t.Line(DUST))
        end)

        it("reports a failing read once, not on every tooltip", function()
            local t = Setup()
            t.broken = true
            assert.is_nil(t.Line(THREAD))
            assert.is_nil(t.Line(THREAD))
            assert.equals(1, #t.errors)
            t.broken = false
            t.events.Fire("BAG_UPDATE_DELAYED")
            assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
        end)
    end)

    describe("expandOthers off", function()
        -- Recipe 1 (Tailoring) needs a bolt that Tailoring makes from thread, and a rod that
        -- Enchanting makes from dust.
        local ROD = 40
        local function Closed()
            return Setup({
                slots = { [1] = { Slot(1, BOLT), Slot(1, ROD) } },
                settings = { expandOthers = false, recipes = {
                    [101] = { recipeID = 1, yield = 1, profession = TAILORING, reagents = { { id = BOLT, qty = 1 } } },
                    [BOLT] = { recipeID = 5, yield = 1, profession = TAILORING, reagents = { { id = THREAD, qty = 3 } } },
                    [ROD] = { recipeID = 6, yield = 1, profession = ENCHANTING, reagents = { { id = DUST, qty = 2 } } },
                } },
            })
        end

        it("shows the same materials whichever profession is open, or none", function()
            local t = Closed()
            for _, open in ipairs({ false, TAILORING, ENCHANTING }) do
                t.profession = open or nil
                t.events.Fire("TRADE_SKILL_SHOW") -- forgets the remembered numbers
                assert.equals("Craft list: need 12, have 0", t.Line(THREAD))
                assert.equals("Craft list: need 4, have 0", t.Line(ROD))
                assert.is_nil(t.Line(BOLT))
                assert.is_nil(t.Line(DUST))
            end
        end)
    end)

    describe("client without the tooltip API", function()
        for _, missing in ipairs({ "TooltipDataProcessor", "Enum" }) do
            it("starts without a hook or an error when " .. missing .. " lacks it", function()
                local t = Setup({ noAPI = missing })
                assert.equals(0, #t.hooks)
                t.events.Fire("BAG_UPDATE_DELAYED")
                t.addon.HandleMaterialsCommand("tooltip", "")
                assert.is_false(t.db.tooltip)
            end)
        end
    end)
end)
