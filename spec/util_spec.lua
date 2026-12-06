-- Unit specs for the frame-free helpers in Util.lua, run with: busted spec/util_spec.lua

local helpers = require("helpers")

describe("Util", function()
    local addon
    before_each(function() addon = helpers.FakeAddon() end)

    describe("ApplyDefaults", function()
        local DEFAULTS = { on = true, size = 10, name = "x" }

        it("fills missing keys and keeps the rest", function()
            local db = { size = 3 }
            addon.ApplyDefaults(db, DEFAULTS)
            assert.same({ on = true, size = 3, name = "x" }, db)
        end)

        it("keeps a value of another type without typed", function()
            local db = { size = "big" }
            addon.ApplyDefaults(db, DEFAULTS)
            assert.equal("big", db.size)
        end)

        it("with overwrite resets every key", function()
            local db = { on = false, size = 3, extra = 1 }
            addon.ApplyDefaults(db, DEFAULTS, { overwrite = true })
            assert.same({ on = true, size = 10, name = "x", extra = 1 }, db)
        end)

        it("with typed resets values whose type differs", function()
            local db = { on = "yes", size = 3, name = 5 }
            addon.ApplyDefaults(db, DEFAULTS, { typed = true })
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
end)
