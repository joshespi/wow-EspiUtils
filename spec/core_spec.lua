-- Unit specs for AfterCombat and WhenFrame in Core.lua, run with: busted spec/core_spec.lua
-- Core's frames are captured so their events can be fired.

local helpers = require("helpers")

local GLOBALS = {
    "CreateFrame", "InCombatLockdown", "geterrorhandler", "C_AddOns", "IsAddOnLoaded",
    "GetAddOnInfo", "EventUtil",
}

describe("Core", function()
    local restore, addon, w, events

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        w = { combat = false, errors = {}, loaded = {}, waiting = {} }
        _G.InCombatLockdown = function() return w.combat end
        _G.geterrorhandler = function()
            return function(err) w.errors[#w.errors + 1] = err end
        end
        _G.C_AddOns = {
            IsAddOnLoaded = function(name) return w.loaded[name] or false end,
            DoesAddOnExist = function(name) return name ~= "Blizzard_Gone" end,
        }
        _G.EventUtil = nil
        events = helpers.FakeEvents()
        _G.CreateFrame = events.CreateFrame
        addon = helpers.FakeAddon()
    end)
    after_each(function() restore() end)

    local function Fire(...) events.Fire(...) end

    local function LeaveCombat()
        w.combat = false
        Fire("PLAYER_REGEN_ENABLED")
    end

    local function Load(name)
        w.loaded[name] = true
        Fire("ADDON_LOADED", name)
    end

    describe("AfterCombat", function()
        it("runs at once out of combat", function()
            local runs = 0
            addon.AfterCombat("a", function() runs = runs + 1 end)
            assert.equals(1, runs)
        end)

        it("keeps the last function per key and runs it once", function()
            local ran = {}
            w.combat = true
            addon.AfterCombat("a", function() ran[#ran + 1] = "first" end)
            addon.AfterCombat("a", function() ran[#ran + 1] = "second" end)
            assert.same({}, ran)
            LeaveCombat()
            assert.same({ "second" }, ran)
            Fire("PLAYER_REGEN_ENABLED")
            assert.same({ "second" }, ran)
        end)

        it("runs every key", function()
            local ran = {}
            w.combat = true
            addon.AfterCombat("a", function() ran.a = true end)
            addon.AfterCombat("b", function() ran.b = true end)
            LeaveCombat()
            assert.same({ a = true, b = true }, ran)
        end)

        it("runs the other callbacks when one fails", function()
            local runs = 0
            w.combat = true
            -- All fail, so the result doesn't depend on the queue's order.
            for _, key in ipairs({ "a", "b", "c" }) do
                addon.AfterCombat(key, function()
                    runs = runs + 1
                    error("boom " .. key)
                end)
            end
            LeaveCombat()
            assert.equals(3, runs)
            assert.equals(3, #w.errors)
        end)
    end)

    describe("WhenFrame", function()
        local frame, found, got

        local function Get() return found end
        local function Use(f) got[#got + 1] = f end

        before_each(function()
            frame, found, got = {}, nil, {}
        end)

        local function UseEventUtil()
            _G.EventUtil = { ContinueOnAddOnLoaded = function(name, fn) w.waiting[name] = fn end }
        end

        it("runs at once when the frame exists", function()
            found = frame
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.equals(1, #got)
            assert.equals(frame, got[1])
        end)

        it("waits for the owner to load with ContinueOnAddOnLoaded", function()
            UseEventUtil()
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.equals(0, #got)
            found = frame
            w.waiting.Blizzard_UI()
            assert.equals(frame, got[1])
        end)

        it("waits for the owner's ADDON_LOADED without EventUtil", function()
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            found = frame
            Load("Blizzard_Other")
            assert.equals(0, #got)
            Load("Blizzard_UI")
            assert.equals(1, #got)
            Load("Blizzard_UI")
            assert.equals(1, #got)
        end)

        it("reports a missing frame once", function()
            addon.WhenFrame(Get, "Blizzard_UI", Use, { missing = "no frame" })
            assert.same({}, addon.messages)
            Load("Blizzard_UI")
            Load("Blizzard_UI")
            assert.same({ "no frame" }, addon.messages)
            assert.equals(0, #got)
        end)

        it("runs a missing function instead of printing", function()
            UseEventUtil()
            local reports = 0
            addon.WhenFrame(Get, "Blizzard_UI", Use, { missing = function() reports = reports + 1 end })
            w.waiting.Blizzard_UI()
            assert.equals(1, reports)
            assert.same({}, addon.messages)
        end)

        it("reports at once when the owner is already loaded", function()
            w.loaded.Blizzard_UI = true
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.same({ "couldn't find a Blizzard frame to attach to." }, addon.messages)
        end)

        it("does not wait for an addon this client doesn't have, or for none", function()
            addon.WhenFrame(Get, "Blizzard_Gone", Use, { missing = "gone" })
            addon.WhenFrame(Get, nil, Use, { missing = "none" })
            assert.same({ "gone", "none" }, addon.messages)
        end)

        it("with opts.combat waits for combat to end", function()
            found, w.combat = frame, true
            addon.WhenFrame(Get, nil, Use, { combat = true })
            assert.equals(0, #got)
            LeaveCombat()
            assert.equals(1, #got)
        end)

        it("with opts.combat waits when the owner loads during combat", function()
            addon.WhenFrame(Get, "Blizzard_UI", Use, { combat = true })
            found, w.combat = frame, true
            Load("Blizzard_UI")
            assert.equals(0, #got)
            LeaveCombat()
            assert.equals(1, #got)
        end)

        it("without opts.combat runs during combat", function()
            found, w.combat = frame, true
            addon.WhenFrame(Get, nil, Use)
            assert.equals(1, #got)
        end)
    end)
end)
