-- Unit specs for Banner.lua, run with: busted spec/banner_spec.lua
-- A fake clock drives the timers. The banner redraws on the next frame, so most steps end in
-- clock.Advance(0).

local helpers = require("helpers")

local GLOBALS = {
    "C_Timer", "GetTime", "CreateFrame", "UIParent", "InCombatLockdown", "UnitIsDeadOrGhost",
    "IsMounted", "IsInInstance", "UnitIsAFK", "geterrorhandler", "wipe",
}

describe("Banner", function()
    local restore, clock, ui, addon, Banner, frame, title, detail, events
    local state, general, sounds

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        clock = helpers.FakeClock(100)
        ui = helpers.FakeUI()
        state = { lockdown = false, dead = false, mounted = false, afk = false, instance = "none" }
        general = { sound = true, hideMounted = false, hidePvP = false, timedHideInstances = false }
        sounds = 0

        _G.C_Timer = clock.C_Timer
        _G.GetTime = clock.GetTime
        _G.InCombatLockdown = function() return state.lockdown end
        _G.UnitIsDeadOrGhost = function() return state.dead end
        _G.IsMounted = function() return state.mounted end
        _G.IsInInstance = function() return state.instance ~= "none", state.instance end
        _G.UnitIsAFK = function() return state.afk end
        _G.geterrorhandler = function() return error end
        _G.wipe = helpers.Wipe

        addon = helpers.FakeAddon({ General = {
            GetSettings = function() return general end,
            PlaySound = function() sounds = sounds + 1 end,
        } })
        _G.CreateFrame = ui.CreateFrame
        _G.UIParent = ui.New("Frame")
        assert(loadfile("Banner.lua"))("EspiUtils", addon)
        Banner = addon.Banner

        frame = ui.Find({ template = "BackdropTemplate" })[1]
        local strings = ui.Find({ kind = "FontString", parent = frame })
        title, detail = strings[1], strings[2]
        events = ui.created[#ui.created]
        Banner.Init({})
    end)
    after_each(function() restore() end)

    local function Event(event)
        events:Fire("OnEvent", event)
        clock.Advance(0)
    end
    local function StartCombat()
        Event("PLAYER_REGEN_DISABLED")
        state.lockdown = true
    end
    local function EndCombat()
        state.lockdown = false
        Event("PLAYER_REGEN_ENABLED")
    end
    local function Push(alert)
        alert.title = alert.title or alert.key
        Banner.Push(alert)
        clock.Advance(0)
    end
    -- The title on screen, nil when the banner is hidden.
    local function Shown()
        if frame:IsShown() then return title.text end
    end
    -- Whether key is still queued or showing. Writes no visible text for a waiting alert.
    local function Queued(key)
        return Banner.Update(key, "probe")
    end

    describe("priority", function()
        it("shows a timed alert over a persistent one, then the persistent one again", function()
            Push({ key = "fed" })
            assert.equal("fed", Shown())
            assert.is_false(frame:IsMouseEnabled())
            Push({ key = "boosh", duration = 6 })
            assert.equal("boosh", Shown())
            assert.is_true(frame:IsMouseEnabled())
            clock.Advance(6)
            assert.equal("fed", Shown())
            assert.is_false(Queued("boosh"))
            assert.equal(3, sounds) -- the persistent alert's return counts
        end)

        it("shows timed alerts first in, first out", function()
            Push({ key = "a", duration = 4 })
            Push({ key = "b", duration = 4 })
            Push({ key = "c", duration = 4 })
            assert.equal("a", Shown())
            clock.Advance(4)
            assert.equal("b", Shown())
            clock.Advance(4)
            assert.equal("c", Shown())
            clock.Advance(4)
            assert.is_nil(Shown())
        end)

        it("shows the oldest persistent alert", function()
            Banner.Push({ key = "one", title = "one" })
            Banner.Push({ key = "two", title = "two" })
            clock.Advance(0)
            assert.equal("one", Shown())
            Banner.Dismiss("one")
            clock.Advance(0)
            assert.equal("two", Shown())
        end)

        it("keeps the persistent alert already showing over an older one", function()
            state.afk = true
            Push({ key = "older", timed = true })
            Push({ key = "newer" })
            assert.equal("newer", Shown())
            state.afk = false
            Event("PLAYER_FLAGS_CHANGED")
            assert.equal("newer", Shown())
        end)

        it("keeps the timed alert already showing over an older one", function()
            state.afk = true
            Push({ key = "posture", duration = 8, timed = true })
            Push({ key = "boosh", duration = 6 })
            assert.equal("boosh", Shown())
            state.afk = false
            Event("PLAYER_FLAGS_CHANGED")
            assert.equal("boosh", Shown())
            clock.Advance(6)
            assert.equal("posture", Shown())
        end)
    end)

    describe("queue", function()
        it("redraws once, on the next frame, for a burst of pushes", function()
            Banner.Push({ key = "a", title = "a" })
            Banner.Push({ key = "b", title = "b", duration = 3 })
            assert.is_false(frame:IsShown())
            clock.Advance(0)
            assert.equal("b", Shown())
            assert.equal(1, sounds)
        end)

        it("replaces and restarts an alert pushed under the same key", function()
            local shows = 0
            local function onShow() shows = shows + 1 end
            Push({ key = "a", title = "old", duration = 8, onShow = onShow })
            clock.Advance(6)
            Push({ key = "a", title = "new", duration = 8, onShow = onShow })
            assert.equal("new", Shown())
            assert.equal(2, shows)
            assert.equal(1, sounds)
            clock.Advance(7.5)
            assert.equal("new", Shown())
            clock.Advance(0.5)
            assert.is_nil(Shown())
        end)

        it("updates the text without restarting the timer or replaying the sound", function()
            Push({ key = "a", text = "3", duration = 8 })
            clock.Advance(6)
            assert.is_true(Banner.Update("a", "2"))
            assert.equal("2", detail.text)
            assert.equal(1, sounds)
            clock.Advance(2)
            assert.is_nil(Shown())
            assert.is_false(Banner.Update("a", "1"))
        end)

        it("leaves the screen alone when a waiting alert is updated", function()
            Push({ key = "a", text = "shown", duration = 4 })
            Push({ key = "b", text = "old", duration = 4 })
            assert.is_true(Banner.Update("b", "new"))
            assert.equal("shown", detail.text)
            clock.Advance(4)
            assert.equal("new", detail.text)
        end)

        it("drops a dismissed alert and its timer", function()
            Push({ key = "a", duration = 4 })
            Banner.Dismiss("a")
            clock.Advance(0)
            assert.is_nil(Shown())
            assert.is_false(Queued("a"))
            assert.equal(0, clock.pending())
        end)
    end)

    describe("interrupted by combat", function()
        it("resumes with the time left and does not rerun onShow", function()
            local shows = 0
            Push({ key = "a", duration = 8, onShow = function() shows = shows + 1 end })
            clock.Advance(3)

            -- Lockdown isn't set yet when this event fires, and the hide doesn't wait a frame.
            events:Fire("OnEvent", "PLAYER_REGEN_DISABLED")
            assert.is_false(frame:IsShown())
            assert.is_true(Banner.InCombat())
            state.lockdown = true
            clock.Advance(100) -- longer than the wait limit, which is for unstarted alerts
            assert.is_nil(Shown())

            EndCombat()
            assert.is_false(Banner.InCombat())
            assert.equal("a", Shown())
            clock.Advance(2) -- 3 of the 5 left
            StartCombat()
            clock.Advance(10)
            EndCombat()
            clock.Advance(2.5)
            assert.equal("a", Shown())
            clock.Advance(0.5)
            assert.is_nil(Shown())
            assert.equal(1, shows)
        end)

        it("pauses a timed alert that AFK interrupts", function()
            Push({ key = "a", duration = 8, timed = true })
            clock.Advance(5)
            state.afk = true
            Event("PLAYER_FLAGS_CHANGED")
            assert.is_nil(Shown())
            clock.Advance(30)
            state.afk = false
            Event("PLAYER_FLAGS_CHANGED")
            clock.Advance(2.5)
            assert.equal("a", Shown())
            clock.Advance(0.5)
            assert.is_nil(Shown())
        end)
    end)

    describe("wait limit", function()
        it("keeps a timed alert that waited 60 seconds", function()
            StartCombat()
            Push({ key = "boosh", duration = 6 })
            clock.Advance(60)
            EndCombat()
            assert.equal("boosh", Shown())
        end)

        it("drops an unstarted timed alert that waited longer", function()
            local shows = 0
            StartCombat()
            Push({ key = "boosh", duration = 6, onShow = function() shows = shows + 1 end })
            clock.Advance(61)
            EndCombat()
            assert.is_nil(Shown())
            assert.is_false(Queued("boosh"))
            assert.equal(0, shows)
        end)

        it("lets hold and persistent alerts wait as long as it takes", function()
            StartCombat()
            Push({ key = "water", duration = 8, hold = true })
            Push({ key = "fed" })
            clock.Advance(3600)
            EndCombat()
            assert.equal("water", Shown())
            clock.Advance(8)
            assert.equal("fed", Shown())
        end)

        it("counts the wait from the latest push", function()
            StartCombat()
            Push({ key = "boosh", duration = 6 })
            clock.Advance(50)
            Push({ key = "boosh", duration = 6 })
            clock.Advance(50)
            EndCombat()
            assert.equal("boosh", Shown())
        end)
    end)

    describe("visibility", function()
        -- One alert of each kind that the options treat differently.
        local function Kinds()
            return {
                { key = "persistent" },
                { key = "duration", duration = 600 },
                { key = "timed", duration = 600, timed = true },
            }
        end
        -- The keys that show when each kind is queued on its own.
        local function Showing()
            local keys = {}
            for _, alert in ipairs(Kinds()) do
                Push(alert)
                if Shown() == alert.key then keys[#keys + 1] = alert.key end
                Banner.Dismiss(alert.key)
                clock.Advance(0)
            end
            return keys
        end
        local ALL = { "persistent", "duration", "timed" }

        it("shows everything with the options off", function()
            state.mounted, state.instance = true, "pvp"
            assert.same(ALL, Showing())
            assert.is_true(Banner.CanShow())
        end)

        it("hides everything while mounted with hideMounted", function()
            general.hideMounted = true
            assert.same(ALL, Showing())
            state.mounted = true
            assert.same({}, Showing())
            assert.is_false(Banner.CanShow())
        end)

        it("hides everything in battlegrounds and arenas with hidePvP", function()
            general.hidePvP = true
            for _, kind in ipairs({ "pvp", "arena" }) do
                state.instance = kind
                assert.same({}, Showing())
                assert.is_false(Banner.CanShow())
            end
            state.instance = "party"
            assert.same(ALL, Showing())
        end)

        it("hides only timed alerts in instances with timedHideInstances", function()
            general.timedHideInstances = true
            assert.same(ALL, Showing())
            state.instance = "party"
            assert.same({ "persistent", "duration" }, Showing())
            assert.is_true(Banner.CanShow())
        end)

        it("holds only timed alerts while AFK", function()
            state.afk = true
            assert.same({ "persistent", "duration" }, Showing())
            assert.is_true(Banner.CanShow())
        end)

        it("skips the mount and AFK checks on clients without them", function()
            general.hideMounted = true
            _G.IsMounted, _G.UnitIsAFK = nil, nil
            assert.same(ALL, Showing())
        end)

        it("hides everything while dead", function()
            Push({ key = "a" })
            state.dead = true
            Event("PLAYER_DEAD")
            assert.is_nil(Shown())
            assert.is_false(Banner.CanShow())
            state.dead = false
            Event("PLAYER_UNGHOST")
            assert.equal("a", Shown())
        end)

        it("hides everything during a cinematic or movie", function()
            Push({ key = "a" })
            for _, pair in ipairs({
                { "CINEMATIC_START", "CINEMATIC_STOP" },
                { "PLAY_MOVIE", "STOP_MOVIE" },
                { "CINEMATIC_START", "PLAYER_ENTERING_WORLD" },
            }) do
                Event(pair[1])
                assert.is_nil(Shown())
                assert.is_false(Banner.CanShow())
                Event(pair[2])
                assert.equal("a", Shown())
            end
        end)

        it("starts in combat after a reload in combat", function()
            state.lockdown = true
            Banner.Init({})
            assert.is_true(Banner.InCombat())
        end)

        it("tells listeners about mounting only with hideMounted on", function()
            local seen = {}
            Banner.OnVisibilityChanged(function(event, canShow) seen[#seen + 1] = { event, canShow } end)
            state.mounted = true
            Event("PLAYER_MOUNT_DISPLAY_CHANGED")
            assert.same({}, seen)
            general.hideMounted = true
            Event("PLAYER_MOUNT_DISPLAY_CHANGED")
            assert.same({ { "PLAYER_MOUNT_DISPLAY_CHANGED", false } }, seen)
        end)

        it("re-evaluates on Refresh", function()
            Push({ key = "a" })
            general.hideMounted, state.mounted = true, true
            Banner.Refresh()
            clock.Advance(0)
            assert.is_nil(Shown())
        end)
    end)

    describe("previews", function()
        local function HideEverything()
            general.hideMounted, general.hidePvP, general.timedHideInstances = true, true, true
            state.mounted, state.instance, state.afk = true, "arena", true
        end

        it("ignore the hide options", function()
            HideEverything()
            assert.is_true(Banner.Preview({ key = "p", title = "p", duration = 8, timed = true }))
            clock.Advance(0)
            assert.equal("p", Shown())
        end)

        it("run the three test alerts in order despite the hide options", function()
            HideEverything()
            assert.is_true(Banner.Test())
            clock.Advance(0)
            for i = 1, 3 do
                assert.equal("Test alert " .. i, Shown())
                clock.Advance(3)
            end
            assert.is_nil(Shown())
        end)

        local blockers = {
            ["in combat, before lockdown"] = function() Event("PLAYER_REGEN_DISABLED") end,
            ["under combat lockdown"] = function() state.lockdown = true end,
            ["while dead"] = function() state.dead = true end,
            ["during a cinematic"] = function() Event("CINEMATIC_START") end,
            ["during a movie"] = function() Event("PLAY_MOVIE") end,
        }
        for name, block in pairs(blockers) do
            it("are refused " .. name, function()
                block()
                local alert = { key = "p", title = "p" }
                assert.is_false(Banner.Preview(alert))
                assert.is_false(Banner.Test())
                clock.Advance(0)
                assert.is_nil(alert.preview)
                assert.is_false(Queued("p"))
                assert.is_false(Queued("test1"))
                assert.is_nil(Shown())
            end)
        end

        it("wait out combat once queued", function()
            Banner.Preview({ key = "p", title = "p" })
            clock.Advance(0)
            StartCombat()
            assert.is_nil(Shown())
            EndCombat()
            assert.equal("p", Shown())
        end)
    end)

    describe("saved layout", function()
        local function Init(banner)
            local account = { banner = banner }
            Banner.Init(account)
            return account.banner
        end
        local function Point()
            assert.equal(1, #frame.points)
            return frame.points[1]
        end
        local function Default() return { "TOP", UIParent, "TOP", 0, -42 } end

        it("keeps a good position and scale", function()
            assert.same({ x = 10, y = -20, scale = 2 }, Init({ x = 10, y = -20, scale = 2 }))
            assert.equal(2, frame:GetScale())
            -- Offsets are in the frame's scaled units.
            assert.same({ "CENTER", UIParent, "CENTER", 5, -10 }, Point())
        end)

        it("drops a position unless both coordinates are numbers", function()
            for _, bad in ipairs({ { x = 10 }, { y = 10 }, { x = "10", y = 5 }, { x = 5, y = false } }) do
                assert.same({}, Init(bad))
                assert.same(Default(), Point())
            end
        end)

        it("drops a scale outside 0.5 to 2 or not a number", function()
            for _, bad in ipairs({ 0.49, 2.01, 0, "1", true }) do
                assert.same({ x = 1, y = 2 }, Init({ x = 1, y = 2, scale = bad }))
                assert.equal(1, frame:GetScale())
            end
            assert.same({ scale = 0.5 }, Init({ scale = 0.5 }))
            assert.equal(0.5, frame:GetScale())
        end)

        it("replaces a saved value that is not a table", function()
            assert.same({}, Init("junk"))
            assert.same(Default(), Point())
        end)
    end)
end)
