-- Unit specs for Food.lua, run with: busted spec/food_spec.lua
-- Food.lua is loaded fresh for every test with a fake addon and stubbed WoW globals, then
-- InitializeFood runs so the settings exist (lead defaults to 60). The reminder's evaluate
-- function is captured from NewBuffReminderAPI, which is the only way to reach it.

local helpers = require("helpers")

local NOW = 1000
local LEAD = 60
local COUNTDOWN_DELAY = 7

local GLOBALS = {
    "CreateFrame", "Enum", "C_Spell", "C_UnitAuras", "C_Container", "C_Item",
    "GetTime", "UnitOnTaxi", "IsSwimming", "IsPlayerInWorld",
}

describe("Food Evaluate", function()
    local restore
    local evaluate
    local aura        -- what GetAuraDataBySpellName returns
    local taxi
    local swimming
    local bagItem     -- item ID in bag 0 slot 1, or nil

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        aura, taxi, swimming, bagItem = nil, false, false, nil

        _G.CreateFrame = function()
            return {
                RegisterEvent = function() end,
                UnregisterEvent = function() end,
                RegisterUnitEvent = function() end,
                SetScript = function() end,
            }
        end
        _G.Enum = {}
        _G.C_Spell = {
            GetSpellName = function() return "Well Fed" end,
            RequestLoadSpellData = function() end,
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
            NewBuffReminderAPI = function(options)
                evaluate = options.evaluate
                return {
                    Update = function() end,
                    RequestUpdate = function() end,
                    OnRestrictionChanged = function() end,
                }
            end,
            IsSecret = function() return false end,
            AurasSecret = function() return false end,
            Banner = { InCombat = function() return false end },
            FormatCountdown = function(remaining) return tostring(remaining), COUNTDOWN_DELAY end,
            IsWholeInRange = function() return true end,
            LAST_BAG = 0,
            NumSlots = function() return 1 end,
            BagTooltipMatches = function() return true, false end,
        })
        assert(loadfile("Food.lua"))("EspiUtils", addon)
        addon.InitializeFood({})
    end)

    after_each(function() restore() end)

    -- Well Fed with this many seconds left.
    local function Active(remaining)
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
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(100, delay)
        end)

        it("ignores swimming", function()
            Active(LEAD + 100)
            swimming = true
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(100, delay)
        end)
    end)

    describe("Well Fed active, lead or less left", function()
        it("shows the countdown with the FormatCountdown delay", function()
            Active(30)
            local text, icon, delay = evaluate()
            assert.are.equal("Expires in 30", text)
            assert.is_nil(icon)
            assert.are.equal(COUNTDOWN_DELAY, delay)
        end)

        it("counts exactly the lead as due", function()
            Active(LEAD)
            local text = evaluate()
            assert.are.equal("Expires in " .. LEAD, text)
        end)

        it("hides the countdown while swimming and rechecks in 1 second", function()
            Active(30)
            swimming = true
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("still shows when IsSwimming does not exist", function()
            Active(30)
            _G.IsSwimming = nil
            local text, _, delay = evaluate()
            assert.are.equal("Expires in 30", text)
            assert.are.equal(COUNTDOWN_DELAY, delay)
        end)
    end)

    describe("Well Fed missing", function()
        it("says so when the bags hold food", function()
            Missing()
            local text, icon, delay = evaluate()
            assert.are.equal("Food buff missing", text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("hides while swimming and rechecks in 1 second", function()
            Missing()
            swimming = true
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.are.equal(1, delay)
        end)

        it("still shows when IsSwimming does not exist", function()
            Missing()
            _G.IsSwimming = nil
            local text, _, delay = evaluate()
            assert.are.equal("Food buff missing", text)
            assert.are.equal(1, delay)
        end)

        it("treats an aura that already expired as missing", function()
            bagItem = 12345
            Active(-5)
            local text, _, delay = evaluate()
            assert.are.equal("Food buff missing", text)
            assert.are.equal(1, delay)
        end)

        it("shows nothing when there is no food in the bags", function()
            aura = nil
            bagItem = nil
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)
    end)

    describe("no state", function()
        it("shows nothing on a taxi, even when the buff is missing", function()
            Missing()
            taxi = true
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)

        it("shows nothing for an aura with no expiration", function()
            aura = { expirationTime = 0 }
            local text, icon, delay = evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end)
    end)
end)
