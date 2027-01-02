-- Unit specs for the frame-free helpers in Util.lua, run with: busted spec/util_spec.lua

local helpers = require("helpers")

describe("Util", function()
    local addon
    before_each(function() addon = helpers.FakeAddon() end)

    it("SameValue compares tables by their contents, both ways", function()
        local Same = addon.SameValue
        assert.is_true(Same(nil, nil))
        assert.is_true(Same({ a = 1, b = { c = 2 } }, { b = { c = 2 }, a = 1 }))
        assert.is_false(Same({ a = 1 }, { a = 1, b = 2 }))
        assert.is_false(Same({ a = 1, b = 2 }, { a = 1 }))
        assert.is_false(Same({ b = { c = 2 } }, { b = { c = 3 } }))
        assert.is_false(Same({}, nil))
    end)

    describe("ApplyDefaults", function()
        local DEFAULTS = { on = true, size = 10, name = "x" }

        it("fills missing keys and keeps the rest", function()
            local db = { size = 3 }
            addon.ApplyDefaults(db, DEFAULTS)
            assert.same({ on = true, size = 3, name = "x" }, db)
        end)

        it("with overwrite resets every key", function()
            local db = { on = false, size = 3, extra = 1 }
            addon.ApplyDefaults(db, DEFAULTS, { overwrite = true })
            assert.same({ on = true, size = 10, name = "x", extra = 1 }, db)
        end)

        it("resets values whose type differs", function()
            local db = { on = "yes", size = 3, name = 5 }
            addon.ApplyDefaults(db, DEFAULTS)
            assert.same({ on = true, size = 3, name = "x" }, db)
        end)

        it("with valid resets values that fail their check", function()
            local db = { on = false, size = 99 }
            addon.ApplyDefaults(db, DEFAULTS, { valid = { size = function(v) return v <= 20 end } })
            assert.same({ on = false, size = 10, name = "x" }, db)
        end)
    end)

    describe("SubTable", function()
        it("creates a missing table", function()
            local store = {}
            local t = addon.SubTable(store, "k")
            assert.same({}, t)
            assert.equal(t, store.k)
        end)

        it("returns an existing table as is", function()
            local existing = { a = 1 }
            local store = { k = existing }
            assert.equal(existing, addon.SubTable(store, "k"))
        end)

        it("replaces a value that isn't a table", function()
            local store = { k = 5 }
            assert.same({}, addon.SubTable(store, "k"))
            assert.same({}, store.k)
        end)
    end)

    describe("Debounce", function()
        local restore, timer
        before_each(function()
            restore = helpers.SaveGlobals({ "C_Timer" })
            timer = helpers.FakeTimer()
            _G.C_Timer = timer.C_Timer
        end)
        after_each(function() restore() end)

        it("collapses calls made before fn runs into one", function()
            local runs = 0
            local request = addon.Debounce(function() runs = runs + 1 end, 1)
            request()
            request()
            assert.equal(1, timer.pending())
            timer.Flush()
            assert.equal(1, runs)
        end)

        it("lets fn request another run", function()
            local runs, request = 0, nil
            request = addon.Debounce(function()
                runs = runs + 1
                if runs == 1 then request() end
            end)
            request()
            timer.Flush()
            assert.equal(2, runs)
        end)
    end)

    describe("CompactList", function()
        it("keeps what clean returns, in order and past holes, in the same table", function()
            local list = { [1] = "a", [2] = 5, [4] = "b", [9] = "c", note = "x" }
            addon.CompactList(list, function(v) return type(v) == "string" and v:upper() or nil end)
            assert.same({ "A", "B", "C", note = "x" }, list)
        end)

        it("leaves an empty list empty", function()
            local list = {}
            addon.CompactList(list, function(v) return v end)
            assert.same({}, list)
        end)
    end)

    describe("IsWholeInRange", function()
        it("takes whole numbers from min to max only", function()
            assert.is_true(addon.IsWholeInRange(0, 0, 5))
            assert.is_true(addon.IsWholeInRange(5, 0, 5))
            assert.is_false(addon.IsWholeInRange(6, 0, 5))
            assert.is_false(addon.IsWholeInRange(1.5, 0, 5))
            assert.is_false(addon.IsWholeInRange("3", 0, 5))
        end)
    end)

    describe("FormatCountdown", function()
        it("rounds up to the second and says when the text next changes", function()
            local text, delay = addon.FormatCountdown(64.25)
            assert.equal("1:05", text)
            assert.is_near(0.25, delay, 1e-9)
        end)
    end)
end)
