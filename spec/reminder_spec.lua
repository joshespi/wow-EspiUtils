-- Unit specs for Reminder.lua, run with: busted spec/reminder_spec.lua
-- A fake banner records what the reminder API asks of it, and timers run only when fired.

local helpers = require("helpers")

local GLOBALS = { "C_Timer", "IsResting", "IsPlayerInWorld", "PlaySound", "SOUNDKIT",
    "C_Spell", "C_UnitAuras" }

describe("Reminder", function()
    local restore, addon, w, timer

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        w = { canShow = true, canPreview = true, resting = false, inWorld = true,
            pushes = {}, edits = {}, dismisses = {}, timers = {}, listeners = {}, queued = {} }
        timer = helpers.FakeTimer()
        _G.C_Timer = timer.C_Timer
        function _G.C_Timer.NewTimer(delay, fn)
            local t = { delay = delay, fn = fn }
            function t:Cancel() self.cancelled = true end
            w.timers[#w.timers + 1] = t
            return t
        end
        _G.IsResting = function() return w.resting end
        _G.IsPlayerInWorld = function() return w.inWorld end

        local banner = {
            CanShow = function() return w.canShow end,
            Push = function(alert)
                w.pushes[#w.pushes + 1] = alert
                w.queued[alert.key] = alert
            end,
            Update = function(key, text)
                if not w.queued[key] then return false end
                w.edits[#w.edits + 1] = text
                return true
            end,
            Dismiss = function(key)
                w.dismisses[#w.dismisses + 1] = key
                w.queued[key] = nil
            end,
            Preview = function(alert)
                if not w.canPreview then return false end
                alert.preview = true
                w.pushes[#w.pushes + 1] = alert
                w.queued[alert.key] = alert
                return true
            end,
            OnVisibilityChanged = function(fn) w.listeners[#w.listeners + 1] = fn end,
        }
        addon = helpers.FakeAddon({ Banner = banner })
        assert(loadfile("Reminder.lua"))("EspiUtils", addon)
    end)
    after_each(function() restore() end)

    local DEFAULTS = { enabled = true, hideResting = true, lead = 120 }

    -- A reminder whose evaluate returns w.text, w.icon, w.delay and w.action.
    local function NewAPI(extra)
        local settings = { enabled = true, hideResting = true, lead = 120 }
        local o = {
            key = "rebuff", command = "rebuff", label = "Rebuff", title = "Rebuff", icon = "default",
            defaults = DEFAULTS, maxLead = 600,
            settings = function() return settings end,
            ready = function() return not w.unready end,
            track = function() w.tracks = (w.tracks or 0) + 1 end,
            evaluate = function()
                w.evaluations = (w.evaluations or 0) + 1
                return w.text, w.icon, w.delay, w.action
            end,
        }
        for k, v in pairs(extra or {}) do o[k] = v end
        return addon.NewBuffReminderAPI(o), o, settings
    end

    describe("Load", function()
        it("replaces values of the wrong type with the default", function()
            local api = NewAPI()
            for _, bad in ipairs({ "yes", -1, {} }) do
                local saved = { enabled = bad, hideResting = bad, lead = bad }
                api.Load(saved)
                assert.same(DEFAULTS, saved)
            end
        end)

        it("leaves good values unchanged", function()
            local saved = { enabled = false, hideResting = false, lead = 0 }
            NewAPI().Load(saved)
            assert.same({ enabled = false, hideResting = false, lead = 0 }, saved)
        end)
    end)

    describe("General", function()
        local store, refreshes

        before_each(function()
            refreshes = 0
            addon.Banner.Refresh = function() refreshes = refreshes + 1 end
            store = { sound = "yes", hidePvP = true }
            addon.InitGeneral(store)
        end)

        local function Defaults(extra)
            local t = { sound = false, hideMounted = false, hidePvP = false, timedHideInstances = false,
                clickFix = true, soundChoice = "raidwarning", snooze = 5 }
            for k, v in pairs(extra or {}) do t[k] = v end
            return t
        end

        it("replaces saved values that aren't booleans with the default", function()
            assert.equals(store, addon.General.GetSettings())
            assert.same(Defaults({ hidePvP = true }), store)
        end)

        it("Set saves a boolean, refreshes the banner and ignores unknown keys", function()
            addon.General.Set("hideMounted", 1)
            assert.is_true(store.hideMounted)
            assert.equals(1, refreshes)
            addon.General.Set("unknown", true)
            assert.is_nil(store.unknown)
            assert.equals(1, refreshes)
        end)

        it("Reset restores every default", function()
            addon.General.Set("sound", true)
            addon.General.Reset()
            assert.same(Defaults(), store)
            assert.equals(2, refreshes)
        end)

        it("Set leaves the settings that aren't booleans alone", function()
            addon.General.Set("soundChoice", true)
            addon.General.Set("snooze", true)
            assert.same(Defaults({ hidePvP = true }), store)
            assert.equals(0, refreshes)
        end)

        it("replaces a bad saved sound or snooze, and keeps a good one", function()
            for _, bad in ipairs({ "nope", "", 8959, true, {} }) do
                local saved = { soundChoice = bad }
                addon.InitGeneral(saved)
                assert.equals("raidwarning", saved.soundChoice)
            end
            for _, bad in ipairs({ 0, 61, -5, 1.5, "10", false, {}, 0 / 0, math.huge }) do
                local saved = { snooze = bad }
                addon.InitGeneral(saved)
                assert.equals(5, saved.snooze)
            end
            for _, good in ipairs({ 1, 60 }) do
                local saved = { soundChoice = "map_ping", snooze = good }
                addon.InitGeneral(saved)
                assert.same(Defaults({ soundChoice = "map_ping", snooze = good }), saved)
            end
        end)

        it("SetSnooze takes only a whole number from 1 to 60", function()
            for _, bad in ipairs({ 0, 61, 2.5, "10" }) do
                assert.is_false(addon.General.SetSnooze(bad))
            end
            assert.is_false(addon.General.SetSnooze(nil))
            assert.equals(5, addon.General.GetSnooze())
            assert.is_true(addon.General.SetSnooze(60))
            assert.equals(60, store.snooze)
        end)

        describe("sounds", function()
            local CHOICES = {
                { "raidwarning", "Raid warning", "RAID_WARNING" },
                { "readycheck", "Ready check", "READY_CHECK" },
                { "alarmclock", "Alarm clock", "ALARM_CLOCK_WARNING_3" },
                { "map_ping", "Map ping", "MAP_PING" },
                { "bnettoast", "Battle.net toast", "UI_BNET_TOAST" },
            }
            local played

            before_each(function()
                played = {}
                _G.PlaySound = function(id) played[#played + 1] = id end
                _G.SOUNDKIT = {}
                for i, sound in ipairs(CHOICES) do _G.SOUNDKIT[sound[3]] = 100 + i end
            end)

            it("plays each choice", function()
                for i, sound in ipairs(CHOICES) do
                    assert.is_true(addon.General.SetSound(sound[1]))
                    addon.General.PlaySound()
                    assert.equals(sound[2], addon.General.SoundLabel())
                    assert.equals(100 + i, played[i])
                end
            end)

            it("steps through them in order, playing each, and wraps", function()
                for _ = 1, #CHOICES do addon.General.NextSound() end
                assert.same({ 102, 103, 104, 105, 101 }, played)
                assert.equals("raidwarning", store.soundChoice)
            end)

            it("refuses an unknown choice", function()
                assert.is_false(addon.General.SetSound("nope"))
                assert.is_false(addon.General.SetSound(nil))
                assert.equals("raidwarning", store.soundChoice)
            end)

            it("leaves off a sound the client lacks, but keeps it saved", function()
                _G.SOUNDKIT.ALARM_CLOCK_WARNING_3 = nil
                store.soundChoice = "alarmclock"
                assert.equals("Raid warning", addon.General.SoundLabel())
                addon.General.PlaySound()
                assert.same({ 101 }, played)
                assert.equals("alarmclock", store.soundChoice)
                assert.is_false(addon.General.SetSound("alarmclock"))
                addon.General.SetSound("readycheck")
                addon.General.NextSound()
                assert.equals("map_ping", store.soundChoice)
            end)

            it("uses the known IDs without SOUNDKIT", function()
                _G.SOUNDKIT = nil
                addon.General.PlaySound()
                for _ = 1, 3 do addon.General.NextSound() end
                assert.same({ 8959, 8960, 3175, 8959 }, played)
            end)

            it("stays quiet without PlaySound", function()
                _G.PlaySound = nil
                assert.has_no.errors(addon.General.PlaySound)
            end)
        end)
    end)

    describe("NewBuffReminderAPI", function()
        local api, settings

        before_each(function()
            local _
            api, _, settings = NewAPI()
            w.text, w.icon = "expires in 1:30", "spell"
        end)

        it("pushes the first alert", function()
            api.Update()
            assert.equals(1, #w.pushes)
            assert.same({ key = "rebuff", title = "Rebuff", text = "expires in 1:30", icon = "spell" }, w.pushes[1])
        end)

        it("edits the countdown in place instead of pushing again", function()
            api.Update()
            w.text = "expires in 1:29"
            api.Update()
            assert.equals(1, #w.pushes)
            assert.same({ "expires in 1:29" }, w.edits)
        end)

        it("pushes again when the icon changes", function()
            api.Update()
            w.icon = "other"
            api.Update()
            assert.equals(2, #w.pushes)
            assert.equals("other", w.pushes[2].icon)
            assert.same({}, w.edits)
        end)

        it("uses the default icon, and still edits in place", function()
            w.icon = nil
            api.Update()
            api.Update()
            assert.equals("default", w.pushes[1].icon)
            assert.equals(1, #w.pushes)
            assert.equals(1, #w.edits)
        end)

        it("pushes again when the banner no longer has the alert", function()
            api.Update()
            w.queued = {}
            api.Update()
            assert.equals(2, #w.pushes)
        end)

        it("dismisses when there is nothing to say, then pushes anew", function()
            api.Update()
            w.text = nil
            api.Update()
            assert.same({ "rebuff" }, w.dismisses)
            w.text = "missing"
            api.Update()
            assert.equals(2, #w.pushes)
        end)

        it("schedules the next check, replacing the earlier timer", function()
            w.delay = 5
            api.Update()
            w.delay = 0.01
            api.Update()
            assert.equals(5, w.timers[1].delay)
            assert.is_true(w.timers[1].cancelled)
            assert.equals(0.05, w.timers[2].delay)
            w.delay, w.text = nil, "from timer"
            w.timers[2].fn()
            assert.same({ "expires in 1:30", "from timer" }, w.edits)
            assert.equals(2, #w.timers)
        end)

        it("does not evaluate while hidden", function()
            local hidden = {
                function() settings.enabled = false end,
                function() w.resting = true end,
                function() w.canShow = false end,
            }
            for _, hide in ipairs(hidden) do
                settings.enabled, w.resting, w.canShow = true, false, true
                hide()
                api.Update()
            end
            assert.is_nil(w.evaluations)
            assert.equals(3, w.tracks)
            assert.same({ "rebuff", "rebuff", "rebuff" }, w.dismisses)
        end)

        it("shows while resting with hideResting off", function()
            w.resting = true
            api.SetHideResting(false)
            assert.equals(1, #w.pushes)
        end)

        it("does not track or evaluate until ready", function()
            w.unready = true
            api.Update()
            assert.is_nil(w.tracks)
            assert.is_nil(w.evaluations)
            assert.same({ "rebuff" }, w.dismisses)
        end)

        it("collapses requested updates into one", function()
            api.RequestUpdate()
            api.RequestUpdate()
            timer.Flush()
            assert.equals(1, w.evaluations)
        end)

        it("hides on a restriction change and updates on the next frame", function()
            api.Update()
            api.OnRestrictionChanged()
            assert.same({ "rebuff" }, w.dismisses)
            assert.equals(1, w.evaluations)
            timer.Flush()
            assert.equals(2, w.evaluations)
        end)

        it("updates on visibility events only when the answer changes or on entering the world", function()
            local notify = w.listeners[1]
            notify("PLAYER_DEAD", false)
            assert.equals(1, w.evaluations)
            notify("PLAYER_DEAD", false)
            assert.equals(1, w.evaluations)
            notify("PLAYER_ENTERING_WORLD", false)
            assert.equals(2, w.evaluations)
            notify("PLAYER_ALIVE", true)
            assert.equals(3, w.evaluations)
            w.inWorld = false
            notify("PLAYER_DEAD", false)
            assert.equals(3, w.evaluations)
            assert.equals(8, w.tracks) -- once per event, and once per update
        end)

        it("pushes a changed action, but not an equal one", function()
            local function Tick(action)
                w.action = action
                api.Update()
                return #w.pushes
            end
            local before = Tick({ type = "spell", spell = "Fort", unit = "party1", guid = "Bob" })
            assert.same(w.action, w.pushes[before].action)
            assert.equals(before, Tick({ type = "spell", spell = "Fort", unit = "party1", guid = "Bob" }))
            assert.equals(before + 1, Tick({ type = "spell", spell = "Fort", unit = "party1", guid = "Eve" }))
            assert.equals(before + 2, Tick({ type = "item", item = "item:1" }))
            assert.equals(before + 3, Tick(nil))
            assert.is_nil(w.pushes[before + 3].action)
            assert.equals(before + 3, Tick(nil))
        end)

        it("previews without an action", function()
            w.action = { type = "item", item = "item:1" }
            api.Preview()
            assert.is_nil(w.pushes[#w.pushes].action)
        end)

        it("previews for 5 seconds, then replaces the preview with a push", function()
            api.Update()
            assert.is_true(api.Preview())
            assert.equals("Preview", w.pushes[2].text)
            assert.equals(5, w.timers[1].delay)
            w.timers[1].fn()
            assert.equals(3, #w.pushes)
            assert.equals("expires in 1:30", w.pushes[3].text)
            assert.same({}, w.edits)
        end)

        it("refuses a preview the banner or module blocks", function()
            w.canPreview = false
            assert.is_false(api.Preview())
            local blocked = NewAPI({ ready = function() return false end })
            w.canPreview = true
            assert.is_false(blocked.Preview())
            assert.equals(0, #w.pushes)
            assert.equals(0, #w.timers)
        end)

        it("accepts only a whole lead from 0 to the maximum", function()
            for _, bad in ipairs({ -1, 601, 1.5, "60" }) do
                assert.is_false(api.SetLead(bad))
            end
            assert.equals(120, settings.lead)
            assert.is_true(api.SetLead(0))
            assert.equals(0, settings.lead)
            assert.is_true(api.SetLead(600))
            assert.equals(600, settings.lead)
        end)

        it("restores the defaults", function()
            settings.enabled, settings.hideResting, settings.lead = false, false, 5
            api.ResetDefaults()
            assert.same(DEFAULTS, settings)
            assert.equals(1, #w.pushes)
        end)
    end)

    describe("setup", function()
        local api, calls, frame

        before_each(function()
            calls = {}
            api = NewAPI({ track = function() calls[#calls + 1] = "track" end,
                evaluate = function() calls[#calls + 1] = "evaluate" end })
            frame = { RegisterEvent = function(_, event) calls[#calls + 1] = event end }
            _G.C_Spell = { GetSpellName = function() end }
            _G.C_UnitAuras = { GetAuraDataBySpellName = function() end }
        end)

        it("fixes a bad lead in place", function()
            for _, lead in ipairs({ -1, 1.5, 601, "5" }) do
                local store = { enabled = false, lead = lead }
                assert.is_true(api.Load(store))
                assert.same({ enabled = false, hideResting = true, lead = 120 }, store)
            end
            local store = { lead = 600 }
            api.Load(store)
            assert.equals(600, store.lead)
        end)

        it("still loads the settings when an aura API is missing", function()
            for _, name in ipairs({ "C_Spell", "C_UnitAuras" }) do
                local was = _G[name]
                for _, value in ipairs({ false, {} }) do
                    _G[name] = value or nil
                    local store = {}
                    assert.is_false(api.Load(store))
                    assert.same(DEFAULTS, store)
                end
                _G[name] = was
            end
        end)

        it("tracks, registers the events in order, then updates", function()
            api.Start(frame, { "B", "A" }, function() calls[#calls + 1] = "registered" end)
            assert.same({ "track", "B", "A", "registered", "track", "evaluate" }, calls)
        end)

        it("does not update before the player is in the world", function()
            w.inWorld = false
            api.Start(frame, { "A" })
            assert.same({ "track", "A" }, calls)
        end)
    end)

    describe("HandleReminderCommand", function()
        local r, enabled, set, previewed

        local function Run(action, value)
            addon.messages = {}
            addon.HandleReminderCommand(r, action, value)
            return addon.messages
        end

        before_each(function()
            enabled, set, previewed = true, {}, true
            r = {
                label = "Water", command = "water",
                enabled = function() return enabled end,
                setEnabled = function(on) enabled = on end,
                preview = function() return previewed end, previewNote = ", note",
                statusDetail = function() return "Every 30 minutes." end,
                valueWord = "interval", valueUsage = "interval <minutes>",
                setValue = function(n)
                    set[#set + 1] = n or "nil"
                    return n == 10
                end,
                valueSet = function(n) return "Set to " .. n .. "." end,
                valueError = "Bad number.",
            }
        end)

        it("turns the reminder off and on", function()
            assert.same({ "Water reminders disabled." }, Run("off"))
            assert.is_false(enabled)
            assert.same({ "Water reminders enabled." }, Run("on"))
            assert.is_true(enabled)
        end)

        it("sets the number, or says what is wrong with it", function()
            assert.same({ "Set to 10." }, Run("interval", "10"))
            assert.same({ "Bad number." }, Run("interval", "soon"))
            assert.same({ 10, "nil" }, set)
        end)

        it("prints the status for no word and for status", function()
            assert.same({ "Water reminders enabled. Every 30 minutes." }, Run(""))
            enabled = false
            assert.same({ "Water reminders disabled. Every 30 minutes." }, Run("status"))
        end)

        it("previews, saying when that is blocked", function()
            assert.same({}, Run("test"))
            previewed = false
            assert.same({ "Preview available while alive and out of combat, note." }, Run("test"))
        end)

        it("prints the usage for anything else", function()
            assert.same({ "Use /espiutils water [on | off | status | interval <minutes> | test]." }, Run("dance"))
        end)
    end)

    describe("HandleBuffReminderCommand", function()
        local o, settings

        local function Run(action, value)
            addon.messages = {}
            addon.HandleBuffReminderCommand(o, action, value)
            return addon.messages
        end

        before_each(function()
            local _
            _, o, settings = NewAPI({ statusExtra = function() return " Extra." end })
        end)

        it("reports the lead and any extra status", function()
            assert.same({ "Rebuff reminders enabled. Expiry warning: 120 seconds. Extra." }, Run("status"))
            settings.lead = 0
            assert.same({ "Rebuff reminders enabled. Expiry warning: off. Extra." }, Run("status"))
        end)

        it("sets the lead", function()
            assert.same({ "Expiry warning set to 30 seconds." }, Run("lead", "30"))
            assert.equals(30, settings.lead)
            assert.same({ "Missing-buff reminders only." }, Run("lead", "0"))
            assert.same({ "Enter a whole number from 0 to 600. Use 0 for missing-buff reminders only." },
                Run("lead", "601"))
            assert.equals(0, settings.lead)
        end)

        it("turns the reminder off", function()
            assert.same({ "Rebuff reminders disabled." }, Run("off"))
            assert.is_false(settings.enabled)
        end)
    end)
end)
