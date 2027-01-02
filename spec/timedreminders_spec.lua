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

    it("a preview hands the alert to the banner and leaves the interval alone", function()
        local preview
        addon.Banner.Preview = function(alert) preview = alert return true end
        addon.InitializeTimedReminders({})
        local before = #delays
        assert.is_true(addon.Timed.Test("water"))
        assert.equal("water", preview.key)
        assert.equal(before, #delays)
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

    it("resets saved values of the wrong type to the default", function()
        for _, bad in ipairs({ "yes", 0, {} }) do
            local store = { water = { enabled = bad, minutes = bad } }
            local water = store.water
            addon.InitializeTimedReminders(store)
            assert.equal(water, store.water)
            assert.is_true(water.enabled)
            assert.equal(25, water.minutes)
        end
    end)

    it("leaves good saved settings unchanged", function()
        local function Good()
            return {
                posture = { enabled = true, minutes = 10, lastShown = 5000 - 60 },
                water = { enabled = false, minutes = 180 }, standup = { enabled = false, minutes = 1 },
            }
        end
        local store = Good()
        addon.InitializeTimedReminders(store)
        assert.same(Good(), store)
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

        it("snoozes for the chosen time", function()
            addon.General.SetSnooze(2)
            FireOnce().onRightClick()
            clock.Advance(2 * 60 - 1)
            assert.equal(1, #pushed)
            clock.Advance(1)
            assert.equal(2, #pushed)
        end)

        it("snoozes for longer than the interval, also through a reload", function()
            addon.General.SetSnooze(30)
            FireOnce().onRightClick()
            assert.equal(5000 + INTERVAL + 20 * 60, store.posture.lastShown)
            clock.Advance(INTERVAL)
            assert.equal(1, #pushed)
            -- the old timer is replaced by the login's
            addon.Timed.SetEnabled("posture", false)
            store.posture.enabled = true
            delays = {}
            addon.InitializeTimedReminders(store)
            assert.same({ 20 * 60 }, delays)
            clock.Advance(20 * 60 - 1)
            assert.equal(1, #pushed)
            clock.Advance(1)
            assert.equal(2, #pushed)
        end)

        it("restores the snooze on Reset", function()
            addon.General.SetSnooze(30)
            addon.Timed.Reset()
            assert.equal(5, addon.General.GetSnooze())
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

    describe("custom", function()
        local previews

        before_each(function()
            previews = {}
            _G.CopyTable = helpers.CopyTable
            addon.Banner.Preview = function(alert) previews[#previews + 1] = alert return true end
        end)

        local function Entry(id, fields)
            local entry = { id = id, title = "Title " .. id, text = "", minutes = 10, enabled = true, lastShown = 5000 }
            for key, value in pairs(fields or {}) do entry[key] = value end
            return entry
        end
        local function Start(list)
            addon.InitializeCustomReminders(list)
            dismissed = {}
            return list
        end
        -- Runs /espiutils custom and returns the lines it printed.
        local function Run(action, value)
            for i = #addon.messages, 1, -1 do addon.messages[i] = nil end
            addon.HandleCustomReminderCommand(action, value or "")
            return addon.messages
        end
        local function Titles(list)
            local titles = {}
            for i, entry in ipairs(list) do titles[i] = entry.id .. " " .. entry.title end
            return titles
        end

        it("fires, restarts and snoozes like the built-in ones", function()
            local list = Start({ Entry(2, { text = "Now" }) })
            clock.Advance(600)
            assert.equal(1, #pushed)
            local alert = pushed[1]
            assert.same({ "custom2", "Title 2", "Now", true, true },
                { alert.key, alert.title, alert.text, alert.timed, alert.hold })
            alert.onShow()
            assert.equal(5600, list[1].lastShown)
            alert.onRightClick()
            clock.Advance(5 * 60 - 1)
            assert.equal(1, #pushed)
            clock.Advance(1)
            assert.equal(2, #pushed)
        end)

        it("staggers against the built-in three and each other", function()
            addon.InitializeTimedReminders(Overdue().timedReminders)
            Start({ Entry(1, { lastShown = 0 }), Entry(2, { lastShown = 0 }) })
            assert.same({ 0, STAGGER, 2 * STAGGER, 3 * STAGGER, 4 * STAGGER }, delays)
        end)

        it("works when the built-in ones never started", function()
            Start({ Entry(1) })
            assert.same({ 600 }, delays)
        end)

        it("stops at five and reuses a deleted number", function()
            local list = Start({})
            for i = 1, 5 do
                assert.same({ ("Custom reminder %d added: T%d, every 20 min."):format(i, i) }, Run("add", "20 T" .. i))
            end
            assert.same({ "All 5 custom reminders are in use. Delete one with /espiutils custom del <n>." },
                Run("add", "20 T6"))
            assert.equal(5, #list)
            Run("del", "2")
            assert.same({ "1 T1", "3 T3", "4 T4", "5 T5" }, Titles(list))
            Run("add", "20 New")
            assert.same({ "1 T1", "2 New", "3 T3", "4 T4", "5 T5" }, Titles(list))
        end)

        it("cleans a corrupt save in place", function()
            local list = { "junk", Entry(9, { title = "Bad id" }), Entry(3), Entry(3, { title = "Twin" }),
                { id = 4 }, { title = 5, text = {}, id = 5 },
                [9] = Entry(5, { minutes = 0, enabled = "yes", lastShown = "soon", text = 7 }), extra = true }
            Start(list)
            assert.same({ "1 Bad id", "2 Twin", "3 Title 3", "5 Title 5" }, Titles(list))
            assert.same({ id = 5, title = "Title 5", text = "", minutes = 30, enabled = true, lastShown = 5000 }, list[4])
            assert.is_nil(list.extra)
        end)

        it("keeps at most five saved entries", function()
            local list = {}
            for i = 1, 8 do list[i] = Entry(i) end
            Start(list)
            assert.same({ "1 Title 1", "2 Title 2", "3 Title 3", "4 Title 4", "5 Title 5" }, Titles(list))
        end)

        it("starts over from a lastShown too far ahead, but keeps the longest snooze", function()
            local nan = 0 / 0
            for _, last in ipairs({ 5000 + 1e6, math.huge, nan }) do
                delays = {}
                addon.InitializeCustomReminders({ Entry(1, { lastShown = last }) })
                assert.same({ 600 }, delays)
                addon.CustomReminders.Clear(1)
            end
            delays = {}
            Start({ Entry(1, { lastShown = 5000 + 50 * 60 }) })
            assert.same({ 60 * 60 }, delays)
        end)

        it("deletes one that is on screen for good", function()
            local list = Start({ Entry(1) })
            clock.Advance(600)
            local alert = pushed[1]
            assert.same({ "Custom reminder 1 deleted." }, Run("del", "1"))
            assert.same({ "custom1" }, dismissed)
            assert.same({}, list)
            assert.equal(0, clock.pending())
            alert.onShow()
            alert.onRightClick()
            assert.equal(0, clock.pending())
            -- nor may they touch a new one in the same row
            Run("add", "20 New")
            alert.onRightClick()
            assert.equal(1, clock.pending())
            assert.equal(5600, list[1].lastShown)
        end)

        it("saves | as typed and escapes it only for display", function()
            local list = Start({})
            -- chat hands a typed | over as ||
            assert.same({ "Custom reminder 1 added: ||cffff0000Red, every 20 min." }, Run("add", "20 ||cffff0000Red"))
            addon.CustomReminders.SetText(1, "|Hitem:1|hx|h")
            assert.equal("|cffff0000Red", list[1].title)
            assert.equal("|Hitem:1|hx|h", list[1].text)
            assert.same({ "1. ||cffff0000Red: every 20 min, on. ||Hitem:1||hx||h" }, Run("list"))
            Run("test", "1")
            assert.same({ "||cffff0000Red", "||Hitem:1||hx||h" }, { previews[1].title, previews[1].text })
            addon.InitializeCustomReminders(list)
            assert.equal("|cffff0000Red", list[1].title)
        end)

        it("limits by character, never cutting one in half, and strips control characters", function()
            local list = Start({})
            local e = "\195\169" -- e acute
            addon.CustomReminders.SetTitle(1, e:rep(31))
            addon.CustomReminders.SetText(1, " a\n\tb\0c " .. ("\226\130\172"):rep(70))
            assert.equal(e:rep(30), list[1].title)
            assert.equal("a b c " .. ("\226\130\172"):rep(54), list[1].text)
            -- ends in byte 160, a space in some locales
            addon.CustomReminders.SetTitle(1, "voil\195\160")
            assert.equal("voil\195\160", list[1].title)
        end)

        it("keeps a row without a title, which never runs", function()
            local list = Start({})
            addon.CustomReminders.SetText(3, "Only text")
            assert.same({ { id = 3, title = "", text = "Only text", minutes = 30, enabled = true } }, list)
            addon.CustomReminders.SetMinutes(3, 45)
            Start(list)
            assert.equal(0, clock.pending())
            assert.same({ "3. (no title, not running): every 45 min, on. Only text" }, Run("list"))
            assert.same({ "Custom reminder 3 needs a title first." }, Run("test", "3"))
            addon.CustomReminders.SetTitle(3, "Go")
            assert.equal(1, clock.pending())
            addon.CustomReminders.SetTitle(3, "  ")
            assert.same({ "custom3" }, dismissed)
            assert.equal(0, clock.pending())
            assert.equal("Only text", list[1].text)
        end)

        it("leaves the interval alone when the title or text is edited", function()
            local list = Start({ Entry(1) })
            clock.Advance(300)
            local last = list[1].lastShown
            addon.CustomReminders.SetTitle(1, "Renamed")
            addon.CustomReminders.SetText(1, "Reworded")
            assert.equal(last, list[1].lastShown)
            assert.equal(0, #pushed)
            clock.Advance(300)
            assert.equal(1, #pushed)
            assert.same({ "Renamed", "Reworded" }, { pushed[1].title, pushed[1].text })
        end)

        it("survives a reset of the built-in ones", function()
            addon.InitializeTimedReminders({})
            local list = Start({ Entry(1) })
            addon.Timed.Reset()
            assert.same({ Entry(1) }, list)
            assert.same({}, dismissed)
        end)

        it("turns one off and on", function()
            local list = Start({ Entry(1) })
            assert.same({ "Custom reminder 1 disabled." }, Run("off", "1"))
            assert.is_false(list[1].enabled)
            assert.equal(0, clock.pending())
            assert.same({ "Custom reminder 1 enabled." }, Run("on", "1"))
            assert.equal(1, clock.pending())
        end)

        it("answers bad commands without changing anything", function()
            local list = Start({})
            assert.same({ "No custom reminders. Add one with /espiutils custom add <minutes> <title>." }, Run(""))
            for _, value in ipairs({ "", "20", "20  " }) do
                assert.same({ "Use /espiutils custom add <minutes> <title>." }, Run("add", value))
            end
            for _, value in ipairs({ "181 T", "0 T", "soon T", "1.5 T" }) do
                assert.same({ "Enter a whole number from 1 to 180 minutes." }, Run("add", value))
            end
            for _, value in ipairs({ "", "1", "6", "x", "1.5" }) do
                assert.same({ "No custom reminder has that number. See /espiutils custom list." }, Run("del", value))
            end
            assert.same({ "Use /espiutils custom [list | add <minutes> <title> | del <n> | on <n> | off <n> | test <n>]." },
                Run("nonsense"))
            assert.same({}, list)
        end)
    end)
end)
