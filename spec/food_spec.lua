-- Unit specs for Food.lua, run with: busted spec/food_spec.lua
-- Food.lua is loaded fresh for every test with a fake addon and stubbed WoW globals, then
-- InitializeFood runs so the settings exist (lead defaults to 60). The reminder's evaluate
-- function is captured on its way into the real NewBuffReminderAPI, the only way to reach it.
-- Frames come from helpers.FakeEvents, so events can be fired; timers wait for the fake clock.

local helpers = require("helpers")

local NOW = 1000
local LEAD = 60
local COUNTDOWN_DELAY = 7

local GLOBALS = {
    "CreateFrame", "C_Timer", "IsResting", "Enum", "C_Spell", "C_UnitAuras", "C_Container", "C_Item",
    "GetTime", "UnitOnTaxi", "IsSwimming", "IsPlayerInWorld", "UnitLevel",
}

describe("Food Evaluate", function()
    local restore
    local options     -- what Food.lua gave NewBuffReminderAPI
    local clock
    local pushed      -- texts of the alerts pushed to the banner
    local aura        -- what GetAuraDataBySpellName returns
    local taxi
    local swimming
    local bagItem     -- item ID in bag 0 slot 1, or nil
    local food        -- the addon namespace
    local events      -- the fake frames; events.registered also logs spell data requests, in order
    local grants      -- whether that item's tooltip mentions Well Fed; nil: not loaded

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        aura, taxi, swimming, bagItem, grants = nil, false, false, nil, true

        events = helpers.FakeEvents()
        _G.CreateFrame = events.CreateFrame
        clock = helpers.FakeClock(NOW)
        _G.C_Timer = clock.C_Timer
        pushed = {}
        _G.IsResting = function() return false end
        _G.Enum = {}
        _G.C_Spell = {
            GetSpellName = function() return "Well Fed" end,
            RequestLoadSpellData = function() events.registered[#events.registered + 1] = "request" end,
        }
        _G.C_UnitAuras = { GetAuraDataBySpellName = function() return aura end }
        _G.C_Container = { GetContainerItemID = function() return bagItem end }
        -- classID 0 (Consumable), subClassID 5 (Food & Drink)
        _G.C_Item = { GetItemInfoInstant = function() return nil, nil, nil, nil, nil, 0, 5 end }
        _G.GetTime = function() return NOW end
        _G.UnitOnTaxi = function() return taxi end
        _G.IsSwimming = function() return swimming end
        _G.IsPlayerInWorld = function() return false end

        local addon = helpers.FakeAddon({
            Banner = {
                InCombat = function() return false end,
                OnVisibilityChanged = function() end,
                CanShow = function() return true end,
                Push = function(alert) pushed[#pushed + 1] = alert.text end,
                Update = function() return false end,
                Dismiss = function() end,
            },
            FormatCountdown = function(remaining) return tostring(remaining), COUNTDOWN_DELAY end,
            IsWholeInRange = function() return true end,
            LAST_BAG = 0,
            NumSlots = function() return 1 end,
            BagTooltipMatches = function() return grants, false end,
        })
        options = helpers.LoadBuffReminder(addon)
        assert(loadfile("Food.lua"))("EspiUtils", addon)
        food = addon
        addon.InitializeFood({})
    end)

    after_each(function() restore() end)

    -- Well Fed with this many seconds left, food in the bags.
    local function Active(remaining)
        bagItem = 12345
        aura = { expirationTime = NOW + remaining }
    end

    -- No aura, food in the bags.
    local function Missing()
        aura = nil
        bagItem = 12345
    end

    describe("Well Fed active, more than the lead left", function()
        it("shows nothing and waits until the lead starts", function()
            Active(LEAD + 100)
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(100, delay)
        end)

        it("ignores swimming", function()
            Active(LEAD + 100)
            swimming = true
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(100, delay)
        end)
    end)

    describe("Well Fed active, lead or less left", function()
        it("shows the countdown with the FormatCountdown delay", function()
            Active(30)
            local text, icon, delay = options.evaluate()
            assert.are.equal("Expires in 30", text)
            assert.is_nil(icon)
            assert.are.equal(COUNTDOWN_DELAY, delay)
        end)

        it("shows nothing with no food in the bags", function()
            Active(30)
            bagItem = nil
            local text, _, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(delay)
        end)

        it("shows nothing for an expired aura with no food in the bags", function()
            Active(-5)
            bagItem = nil
            assert.is_nil((options.evaluate()))
        end)

        it("counts exactly the lead as due", function()
            Active(LEAD)
            local text = options.evaluate()
            assert.are.equal("Expires in " .. LEAD, text)
        end)

        it("hides the countdown while swimming and rechecks in 1 second", function()
            Active(30)
            swimming = true
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("still shows when IsSwimming does not exist", function()
            Active(30)
            _G.IsSwimming = nil
            local text, _, delay = options.evaluate()
            assert.are.equal("Expires in 30", text)
            assert.are.equal(COUNTDOWN_DELAY, delay)
        end)
    end)

    describe("Well Fed missing", function()
        it("says so when the bags hold food", function()
            Missing()
            local text, icon, delay = options.evaluate()
            assert.are.equal("Food buff missing", text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("hides while swimming and rechecks in 1 second", function()
            Missing()
            swimming = true
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("still shows when IsSwimming does not exist", function()
            Missing()
            _G.IsSwimming = nil
            local text, _, delay = options.evaluate()
            assert.are.equal("Food buff missing", text)
            assert.are.equal(1, delay)
        end)

        it("treats an aura that already expired as missing", function()
            Active(-5)
            local text, _, delay = options.evaluate()
            assert.are.equal("Food buff missing", text)
            assert.are.equal(1, delay)
        end)

        it("rechecks in 1 second while the food's tooltip hasn't loaded", function()
            Missing()
            grants = nil
            local text, _, delay = options.evaluate()
            assert.is_nil(text)
            assert.are.equal(1, delay)
            grants = true
            assert.are.equal("Food buff missing", (options.evaluate()))
        end)

        it("remembers the food it found past one whose tooltip hasn't loaded", function()
            aura = nil
            local reads = 0
            food.NumSlots = function() return 2 end
            _G.C_Container.GetContainerItemID = function(_, slot) return slot end
            food.BagTooltipMatches = function(_, slot)
                reads = reads + 1
                if slot == 2 then return true end
            end
            assert.are.equal("Food buff missing", (options.evaluate()))
            assert.are.equal(2, reads)
            assert.are.equal("Food buff missing", (options.evaluate()))
            assert.are.equal(2, reads)
        end)

        it("shows nothing and doesn't recheck for food that can't give the buff", function()
            Missing()
            grants = false
            local text, _, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(delay)
        end)

        describe("food with a required level", function()
            local required -- item ID -> level; nil: the item hasn't loaded

            before_each(function()
                Missing()
                required = { [12345] = 20 }
                _G.UnitLevel = function() return 19 end
                _G.C_Item.GetItemInfo = function(id)
                    if required[id] then return "Food " .. id, nil, nil, nil, required[id] end
                end
            end)

            it("is ignored below that level", function()
                local text, _, delay = options.evaluate()
                assert.is_nil(text)
                assert.is_nil(delay)
            end)

            it("counts at exactly that level", function()
                required[12345] = 19
                assert.are.equal("Food buff missing", (options.evaluate()))
            end)

            it("is passed over for food the player can eat", function()
                food.NumSlots = function() return 2 end
                _G.C_Container.GetContainerItemID = function(_, slot) return slot end
                required = { [1] = 20, [2] = 5 }
                local _, _, _, action = options.evaluate()
                assert.are.equal("item:2", action.item)
            end)

            it("is checked again in 1 second while its data hasn't loaded", function()
                required = {}
                local text, _, delay = options.evaluate()
                assert.is_nil(text)
                assert.are.equal(1, delay)
                required[12345] = 5
                assert.are.equal("Food buff missing", (options.evaluate()))
            end)

            it("counts once the player levels up, even if UnitLevel lags behind", function()
                assert.is_nil((options.evaluate()))
                events.Fire("PLAYER_LEVEL_UP", 20)
                clock.Advance(0.5)
                assert.same({ "Food buff missing" }, pushed)
            end)
        end)

        it("shows nothing when there is no food in the bags", function()
            aura = nil
            bagItem = nil
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)
    end)

    describe("InitializeFood", function()
        it("resets saved values of the wrong type and leaves good ones unchanged", function()
            local bad = { enabled = "yes", hideResting = 1, lead = "soon" }
            food.InitializeFood(bad)
            assert.same({ enabled = true, hideResting = true, lead = 60 }, bad)
            local good = { enabled = false, hideResting = false, lead = 30 }
            food.InitializeFood(good)
            assert.same({ enabled = false, hideResting = false, lead = 30 }, good)
        end)

        it("returns nothing when the client has what it needs", function()
            assert.is_nil(food.InitializeFood({}))
        end)

        it("registers its events, then asks for the Well Fed name", function()
            assert.same({ "UNIT_AURA", "PLAYER_UPDATE_RESTING", "ADDON_RESTRICTION_STATE_CHANGED",
                "SPELL_DATA_LOAD_RESULT", "BAG_UPDATE_DELAYED", "PLAYER_CONTROL_LOST",
                "PLAYER_CONTROL_GAINED", "PLAYER_LEVEL_UP", "request" }, events.registered)
        end)

        it("loads the settings but registers nothing without the aura API", function()
            _G.C_UnitAuras = nil
            events.registered = {}
            local store = {}
            assert.equal("unsupported", food.InitializeFood(food.SubTable(store, "food")))
            assert.same({ enabled = true, hideResting = true, lead = 60 }, store.food)
            assert.same({}, events.registered)
        end)
    end)

    describe("events", function()
        it("updates a short delay after PLAYER_CONTROL_GAINED, not at once", function()
            Missing()
            events.Fire("PLAYER_CONTROL_GAINED")
            assert.same({}, pushed)
            clock.Advance(0)
            assert.same({}, pushed)
            clock.Advance(0.5)
            assert.same({ "Food buff missing" }, pushed)
        end)

        it("rescans the bags only when the food it found has moved or gone", function()
            local scans = 0
            _G.IsPlayerInWorld = function() return true end
            _G.C_Item.GetItemInfoInstant = function()
                scans = scans + 1
                return nil, nil, nil, nil, nil, 0, 5
            end
            Missing()
            events.Fire("PLAYER_UPDATE_RESTING")
            assert.same({ "Food buff missing" }, pushed)
            assert.equals(1, scans)
            events.Fire("BAG_UPDATE_DELAYED")
            assert.equals(1, scans)
            bagItem = bagItem + 1
            events.Fire("BAG_UPDATE_DELAYED")
            assert.equals(2, scans)
        end)

        it("updates once when the Well Fed spell data loads, ignoring other spells", function()
            Missing()
            events.Fire("SPELL_DATA_LOAD_RESULT", 1)
            assert.same({}, pushed)
            events.Fire("SPELL_DATA_LOAD_RESULT", 19705)
            assert.same({ "Food buff missing" }, pushed)
            events.Fire("SPELL_DATA_LOAD_RESULT", 19705)
            assert.equals(1, #pushed)
        end)

        it("hides when the restriction changes, then checks again on the next frame", function()
            local dismissed = {}
            food.Banner.Dismiss = function(key) dismissed[#dismissed + 1] = key end
            Missing()
            events.Fire("ADDON_RESTRICTION_STATE_CHANGED")
            assert.same({ "food" }, dismissed)
            assert.same({}, pushed)
            clock.Advance(0)
            assert.same({ "Food buff missing" }, pushed)
        end)

        it("still starts on a client that raises an error for an unknown event", function()
            events = helpers.FakeEvents()
            events.unknown.ADDON_RESTRICTION_STATE_CHANGED = true
            _G.CreateFrame = events.CreateFrame
            _G.IsPlayerInWorld = function() return true end
            local addon = helpers.FakeAddon({ Banner = food.Banner, LAST_BAG = 0,
                NumSlots = food.NumSlots, BagTooltipMatches = food.BagTooltipMatches })
            helpers.LoadBuffReminder(addon)
            assert(loadfile("Food.lua"))("EspiUtils", addon)
            Missing()
            addon.InitializeFood({})
            assert.same({ "UNIT_AURA", "PLAYER_UPDATE_RESTING", "SPELL_DATA_LOAD_RESULT", "BAG_UPDATE_DELAYED",
                "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_LEVEL_UP", "request" }, events.registered)
            assert.same({ "Food buff missing" }, pushed)
        end)
    end)

    describe("no state", function()
        it("shows nothing on a taxi, even when the buff is missing", function()
            Missing()
            taxi = true
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)

        it("shows nothing for an aura with no expiration", function()
            aura = { expirationTime = 0 }
            local text, icon, delay = options.evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)
    end)

    describe("click action", function()
        local function Action() return (select(4, options.evaluate())) end

        it("eats the food found, missing or expiring", function()
            local action = { type = "item", item = "item:12345", label = "eat your food", pause = 12,
                pausedText = "Food just used. You can click again in a few seconds." }
            Missing()
            assert.same(action, Action())
            Active(30)
            assert.same(action, Action())
            _G.C_Item.GetItemNameByID = function(id) return "Bread " .. id end
            assert.are.equal("eat Bread 12345", Action().label)
        end)

        it("is absent without an alert", function()
            Active(LEAD + 100)
            assert.is_nil(Action())
            Missing()
            bagItem = nil
            assert.is_nil(Action())
        end)
    end)
end)
