-- Unit specs for TimedReminders.lua, run with: busted spec/timedreminders_spec.lua
-- The clock is fixed and timers only record their delay, so a due time is NOW + delay.

local helpers = require("helpers")

local STAGGER = 120

describe("TimedReminders", function()
    local restore, now, delays, addon

    before_each(function()
        restore = helpers.SaveGlobals({ "C_Timer", "GetTime", "GetServerTime" })
        now, delays = 1000, {}
        _G.GetTime = function() return now end
        _G.GetServerTime = function() return 5000 end
        _G.C_Timer = { NewTimer = function(delay)
            delays[#delays + 1] = delay
            return { Cancel = function() end }
        end }
        addon = helpers.FakeAddon({ Banner = { Push = function() end, Dismiss = function() end } })
        assert(loadfile("TimedReminders.lua"))("EspiUtils", addon)
    end)
    after_each(function() restore() end)

    -- Saved settings where every reminder is overdue, so all are due at once.
    local function Overdue()
        local store = {}
        for _, definition in ipairs(addon.Timed.List()) do
            store[definition.command] = { enabled = true, minutes = 1, lastShown = 0 }
        end
        return { timedReminders = store }
    end

    it("spaces reminders due at the same moment", function()
        addon.InitializeTimedReminders(Overdue())
        assert.same({ 0, STAGGER, 2 * STAGGER }, delays)
    end)

    it("settles when adding the gap rounds the due time down", function()
        -- Just below 4096 the sum needs one bit more than a double has.
        now = 4096 - 60 + 2 ^ -41
        assert.is_true((now + STAGGER) - now < STAGGER)
        -- Fails the test instead of hanging it if the loop never ends.
        debug.sethook(function() error("stagger never settled") end, "", 1e6)
        local ok, err = pcall(addon.InitializeTimedReminders, Overdue())
        debug.sethook()
        assert.is_true(ok, err)
        assert.equal(3, #delays)
    end)

    it("resumes the saved interval on login", function()
        addon.InitializeTimedReminders({ timedReminders = {
            posture = { enabled = true, minutes = 10, lastShown = 5000 - 60 },
            water = { enabled = false }, standup = { enabled = false },
        } })
        assert.same({ 9 * 60 }, delays)
    end)

    it("resets minutes out of range to the default", function()
        local settings = { timedReminders = { water = { minutes = 0 } } }
        addon.InitializeTimedReminders(settings)
        assert.equal(25, settings.timedReminders.water.minutes)
    end)
end)
