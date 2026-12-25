-- Unit specs for TimedReminders.lua, run with: busted spec/timedreminders_spec.lua
-- Time and timers come from a fake clock that only moves when a spec advances it. delays
-- lists what each timer was asked to wait, so a due time is the clock's time then plus that.

local helpers = require("helpers")

local STAGGER = 120

describe("TimedReminders", function()
    local restore, clock, delays, addon, pushed, dismissed

    -- A fake clock starting at start, with the server's time moving along with it.
    local function UseClock(start)
        clock = helpers.FakeClock(start)
        _G.GetTime = clock.GetTime
        _G.GetServerTime = function() return 5000 + (clock.GetTime() - start) end
        _G.C_Timer = { NewTimer = function(delay, callback)
            delays[#delays + 1] = delay
            return clock.C_Timer.NewTimer(delay, callback)
        end }
    end

    before_each(function()
        restore = helpers.SaveGlobals({ "C_Timer", "GetTime", "GetServerTime", "CopyTable", "CreateFrame" })
        delays, pushed, dismissed = {}, {}, {}
        UseClock(1000)
        addon = helpers.FakeAddon({ Banner = {
            Push = function(alert) pushed[#pushed + 1] = alert end,
            Dismiss = function(key) dismissed[#dismissed + 1] = key end,
        } })
        _G.CreateFrame = helpers.FakeEvents().CreateFrame
        assert(loadfile("Reminder.lua"))("EspiUtils", addon)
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
        addon.InitializeTimedReminders(Overdue().timedReminders)
        assert.same({ 0, STAGGER, 2 * STAGGER }, delays)
    end)

    it("settles when adding the gap rounds the due time down", function()
        -- Just below 4096 the sum needs one bit more than a double has.
        local now = 4096 - 60 + 2 ^ -41
        UseClock(now)
        assert.is_true((now + STAGGER) - now < STAGGER)
        -- Fails the test instead of hanging it if the loop never ends.
        debug.sethook(function() error("stagger never settled") end, "", 1e6)
        local ok, err = pcall(addon.InitializeTimedReminders, Overdue().timedReminders)
        debug.sethook()
        assert.is_true(ok, err)
        assert.equal(3, #delays)
    end)

    it("resumes the saved interval on login", function()
        addon.InitializeTimedReminders({
            posture = { enabled = true, minutes = 10, lastShown = 5000 - 60 },
            water = { enabled = false }, standup = { enabled = false },
        })
        assert.same({ 9 * 60 }, delays)
    end)

    it("a preview leaves the interval alone, right-click included", function()
        local preview
        _G.CopyTable = helpers.CopyTable
        addon.Banner.Preview = function(alert) preview = alert return true end
        addon.InitializeTimedReminders({})
        assert.is_true(addon.Timed.Test("water"))
        assert.is_nil(preview.onShow)
        assert.is_nil(preview.onRightClick)
    end)

    it("a disabled reminder no longer pushes others back", function()
        addon.InitializeTimedReminders({
            posture = { enabled = true, minutes = 10 }, water = { enabled = false }, standup = { enabled = false },
        })
        addon.Timed.SetEnabled("posture", false)
        addon.Timed.SetMinutes("water", 10)
        addon.Timed.SetEnabled("water", true)
        assert.equal(10 * 60, delays[#delays])
    end)

    it("resets minutes out of range to the default", function()
        local settings = { timedReminders = { water = { minutes = 0 } } }
        addon.InitializeTimedReminders(settings.timedReminders)
        assert.equal(25, settings.timedReminders.water.minutes)
    end)

    it("runs its chat commands", function()
        addon.InitializeTimedReminders({ water = { enabled = true, minutes = 10 } })
        addon.HandleTimedReminderCommand("water", "interval", "30")
        addon.HandleTimedReminderCommand("water", "interval", "181")
        assert.equal(30, addon.Timed.Get("water").minutes)
        addon.HandleTimedReminderCommand("water", "off", "")
        assert.is_false(addon.Timed.Get("water").enabled)
        addon.HandleTimedReminderCommand("water", "status", "")
        assert.same({
            "Water interval set to 30 min.",
            "Enter a whole number from 1 to 180 minutes.",
            "Water reminders disabled.",
            "Water reminders disabled. Interval: 30 min.",
        }, addon.messages)
    end)

    describe("over time", function()
        local INTERVAL = 10 * 60
        local store

        -- Only posture runs, every 10 minutes, counting from now.
        before_each(function()
            store = {
                posture = { enabled = true, minutes = 10, lastShown = 5000 },
                water = { enabled = false }, standup = { enabled = false },
            }
            addon.InitializeTimedReminders(store)
            dismissed = {}
        end)

        local function Keys()
            local keys = {}
            for i, alert in ipairs(pushed) do keys[i] = alert.key end
            return keys
        end

        -- Advances to the first firing and returns its alert.
        local function FireOnce()
            clock.Advance(INTERVAL)
            assert.same({ "posture" }, Keys())
            return pushed[1]
        end

        it("pushes the alert when due and schedules the next", function()
            clock.Advance(INTERVAL - 1)
            assert.same({}, Keys())
            clock.Advance(1)
            assert.same({ "posture" }, Keys())
            assert.equal(1, clock.pending())
            clock.Advance(INTERVAL)
            assert.same({ "posture", "posture" }, Keys())
        end)

        it("saves lastShown and restarts the interval when the alert shows", function()
            local alert = FireOnce()
            clock.Advance(100) -- held by the banner for a while
            alert.onShow()
            assert.equal(5000 + INTERVAL + 100, store.posture.lastShown)
            assert.equal(1, clock.pending())
            clock.Advance(INTERVAL - 1)
            assert.equal(1, #pushed)
            clock.Advance(1)
            assert.equal(2, #pushed)
        end)

        it("snoozes 5 minutes on a right-click", function()
            FireOnce().onRightClick()
            assert.equal(1, clock.pending())
            clock.Advance(5 * 60 - 1)
            assert.equal(1, #pushed)
            clock.Advance(1)
            assert.equal(2, #pushed)
        end)

        it("keeps the snooze through a reload", function()
            FireOnce().onRightClick()
            clock.Advance(60)
            delays = {}
            addon.InitializeTimedReminders(store)
            assert.same({ 4 * 60 }, delays)
        end)

        it("does not snooze a disabled reminder", function()
            local alert = FireOnce()
            addon.Timed.SetEnabled("posture", false)
            alert.onRightClick()
            assert.equal(0, clock.pending())
            clock.Advance(3600)
            assert.equal(1, #pushed)
        end)

        it("dismisses and stops a reminder that is disabled", function()
            addon.Timed.SetEnabled("posture", false)
            assert.same({ "posture" }, dismissed)
            assert.equal(0, clock.pending())
            clock.Advance(3600)
            assert.same({}, Keys())
        end)

        it("restarts the interval on SetMinutes", function()
            clock.Advance(300)
            assert.is_true(addon.Timed.SetMinutes("posture", 20))
            assert.equal(5300, store.posture.lastShown)
            assert.equal(1, clock.pending())
            clock.Advance(20 * 60 - 1)
            assert.same({}, Keys())
            clock.Advance(1)
            assert.same({ "posture" }, Keys())
        end)

        it("restarts every reminder with its defaults on Reset", function()
            clock.Advance(300)
            addon.Timed.Reset()
            assert.same({ enabled = true, minutes = 40, lastShown = 5300 }, store.posture)
            assert.equal(3, clock.pending())
            clock.Advance(25 * 60 - 1)
            assert.same({}, Keys())
            clock.Advance(1)
            assert.same({ "water" }, Keys())
            clock.Advance(15 * 60)
            assert.same({ "water", "posture" }, Keys())
        end)
    end)
end)
