-- Unit specs for QuestSort.lua, run with: busted spec/questsort_spec.lua
-- A fake quest log stands in for the WoW API. QuestSort.lua is loaded fresh per test,
-- since it reads the quest API and the enums at load.

local unpack = unpack or table.unpack -- luacheck: ignore 143
local helpers = require("helpers")

local GLOBALS = {
    "C_QuestLog", "C_PlayerInfo", "Constants", "Enum", "UnitLevel", "InCombatLockdown", "CreateFrame", "unpack",
    "C_SuperTrack", "C_Timer",
}

-- The game's quest ratings (Enum.RelativeContentDifficulty).
local TRIVIAL, EASY, FAIR, DIFFICULT, IMPOSSIBLE = 0, 1, 2, 3, 4

-- quest: { id, level, title, tag, diff, rating, isHeader, collapsed, isHidden, isTask, isBounty }
-- (diff is the scaled level, defaulting to level; rating is how hard the game calls the
-- quest, defaulting to what its colour would be at that level; false for either means the
-- game gives none)
-- opts: log (quests and headers), watches (quest IDs), cap, refuseAfter (adds refused once
-- this many watches exist), refuseOnce (quest ID whose next add is refused), byID (the game
-- keeps the watches in quest-ID order rather than add order), playerLevel, greenRange
-- (levels below the player before a quest is grey; unset: none is), combat, noEnum,
-- alsoAdds ({ [id] = otherID }: adding id also tracks otherID, as the game may auto-track a
-- quest), missing (name of a C_QuestLog function the client lacks, or "C_QuestLog" or
-- "C_PlayerInfo" for all of it), events (the game fires QUEST_WATCH_LIST_CHANGED on each
-- change: "now", during the call, or a delay in seconds, 0 being the next frame; then
-- sorts wait for w.clock too), waypoint (the super-tracked quest's ID; needs events)
local function Setup(opts)
    local restoreGlobals = helpers.SaveGlobals(GLOBALS)

    local log = opts.log or {}
    local byID = {}
    for _, q in ipairs(log) do
        if q.id then byID[q.id] = q end
    end
    local w = {
        watches = {}, -- quest IDs, in watch order
        adds = 0, removes = 0, calls = 0, frames = 0, messages = {}, combat = opts.combat or false,
    }
    for _, id in ipairs(opts.watches or {}) do w.watches[#w.watches + 1] = id end

    local gameEvents = helpers.FakeEvents()
    w.fire = gameEvents.Fire
    w.registered = gameEvents.owner -- by event: the frame that asked for it
    w.clock = helpers.FakeClock()
    _G.C_Timer = w.clock.C_Timer

    -- C_SuperTrack, and what Blizzard_QuestSuperTracking.lua does with it: untracking the
    -- super-tracked quest clears it, here after the addon's own handlers have run.
    w.super = { quest = opts.waypoint or 0, sets = 0 }
    local function SetQuest(id)
        w.super.quest = id
        w.fire("SUPER_TRACKING_CHANGED")
    end
    _G.C_SuperTrack = opts.events and {
        GetSuperTrackedQuestID = function() return w.super.quest end,
        SetSuperTrackedQuestID = function(id) w.super.sets = w.super.sets + 1 SetQuest(id) end,
        IsSuperTrackingUserWaypoint = function() return w.super.userWaypoint or false end,
        IsSuperTrackingContent = function() return w.super.content or false end,
        IsSuperTrackingMapPin = function() return w.super.mapPin or false end,
        GetSuperTrackedVignette = function() return w.super.vignette end,
    } or nil
    -- The player follows something: a quest ID, or a key of w.super for another kind.
    function w.follow(what)
        if type(what) == "number" then return SetQuest(what) end
        w.super[what] = true
        SetQuest(0)
    end
    local function WatchChanged(id, tracked)
        if not opts.events then return end
        local function Fire()
            w.fire("QUEST_WATCH_LIST_CHANGED", id, tracked)
            if tracked == false and w.super.quest == id then SetQuest(0) end
        end
        if opts.events == "now" then Fire() else w.clock.C_Timer.After(opts.events, Fire) end
    end

    local function AddID(id)
        w.adds = w.adds + 1
        for _, x in ipairs(w.watches) do if x == id then return end end
        if opts.refuseOnce == id then opts.refuseOnce = nil return end
        if opts.refuseAfter and #w.watches >= opts.refuseAfter then return end
        w.watches[#w.watches + 1] = id
        WatchChanged(id, true)
        local also = opts.alsoAdds and opts.alsoAdds[id]
        if also then w.watches[#w.watches + 1] = also end
        if opts.byID then table.sort(w.watches) end
    end
    local function RemoveID(id)
        w.removes = w.removes + 1
        for i, x in ipairs(w.watches) do
            if x == id then
                table.remove(w.watches, i)
                WatchChanged(id, false)
                return
            end
        end
    end

    _G.unpack = unpack
    _G.UnitLevel = function() return opts.playerLevel or 30 end
    _G.InCombatLockdown = function() return w.combat end
    local function LevelOf(q) return q.diff or q.level end
    _G.C_PlayerInfo = {
        GetContentDifficultyQuestForPlayer = function(id)
            local q = byID[id]
            if w.failRating then error("boom") end
            if not q or q.rating == false then return end
            if q.rating then return q.rating end
            local above = LevelOf(q) - _G.UnitLevel("player")
            if above >= 5 then return IMPOSSIBLE elseif above >= 3 then return DIFFICULT elseif above >= -4 then return FAIR end
            return opts.greenRange and -above > opts.greenRange and TRIVIAL or EASY
        end,
    }
    _G.CreateFrame = gameEvents.CreateFrame
    -- A quest event reaching the sort's own frame, registered or not.
    function w.onEvent(event)
        local frame = gameEvents.owner.QUEST_ACCEPTED or gameEvents.frames[#gameEvents.frames]
        frame.scripts.OnEvent(frame, event)
    end
    _G.Constants = opts.cap and { QuestWatchConsts = { MAX_QUEST_WATCHES = opts.cap } } or nil
    if opts.noEnum then
        _G.Enum = nil
    else
        _G.Enum = {
            QuestTag = { Dungeon = 81, Heroic = 85, Raid = 62, Raid10 = 88, Raid25 = 89 },
            RelativeContentDifficulty = { Trivial = TRIVIAL, Easy = EASY, Fair = FAIR, Difficult = DIFFICULT, Impossible = IMPOSSIBLE },
        }
    end

    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #log end,
        GetInfo = function(i)
            local q = log[i]
            if not q then return end
            return { questID = q.id, level = q.level, title = q.title, isHeader = q.isHeader, isCollapsed = q.collapsed,
                isHidden = q.isHidden, isTask = q.isTask, isBounty = q.isBounty }
        end,
        GetNumQuestWatches = function() return #w.watches end,
        GetQuestIDForQuestWatchIndex = function(i) return w.watches[i] end,
        GetLogIndexForQuestID = function(id)
            for i, q in ipairs(log) do if q.id == id then return i end end
        end,
        AddQuestWatch = AddID,
        RemoveQuestWatch = RemoveID,
        GetQuestTagInfo = function(id)
            local q = byID[id]
            return q and q.tag and { tagID = q.tag } or nil
        end,
        GetQuestDifficultyLevel = function(id)
            local q = byID[id]
            if q and q.diff ~= false then return LevelOf(q) end
        end,
    }
    w.api = _G.C_QuestLog -- tests swap functions in to make calls fail
    if opts.missing then
        -- count the calls to what is left
        for name, fn in pairs(w.api) do
            w.api[name] = function(...) w.calls = w.calls + 1 return fn(...) end
        end
        w.api[opts.missing] = nil
        if _G[opts.missing] then _G[opts.missing] = nil end
    end

    local addon = helpers.FakeAddon({
        -- runs at once, unless the events are real or it has a delay: then on w.clock
        Debounce = function(fn, delay)
            if not opts.events and not delay then return fn end
            return function() w.clock.C_Timer.After(delay or 0, fn) end
        end,
        AfterCombat = function(_, fn) w.afterCombat = fn end,
        WhenFrame = function(_, _, attach) w.frames, w.attach = w.frames + 1, attach end,
    })
    w.messages = addon.messages
    function w.clearMessages()
        for i = #w.messages, 1, -1 do w.messages[i] = nil end
    end

    local chunk = assert(loadfile("QuestSort.lua"))
    chunk("EspiUtils", addon)
    w.settings = { questSort = { enabled = opts.enabled or false, order = opts.order or "asc" } }
    w.initResult = addon.InitializeQuestSort(w.settings.questSort)
    w.qs = addon.QuestSort
    w.command = function(action, value) addon.HandleQuestSortCommand(action, value or "") end
    w.addon = addon
    w.db = w.settings.questSort
    w.setupMessages = #w.messages
    w.clearMessages() -- drop anything printed during setup

    function w.restore()
        restoreGlobals()
    end
    function w.last() return w.messages[#w.messages] end
    function w.reset()
        w.adds, w.removes = 0, 0
        w.clearMessages()
    end
    return w
end

-- a quest log header; the log lists the quests under a collapsed one too
local function H(title, collapsed)
    return { title = title, isHeader = true, collapsed = collapsed }
end

local function Q(id, level, extra)
    local q = { id = id, level = level, title = "Q" .. id }
    for k, v in pairs(extra or {}) do q[k] = v end
    return q
end

describe("QuestSort", function()
    local w
    local function Make(opts) w = Setup(opts) return w end
    after_each(function() if w then w.restore() w = nil end end)

    describe("SortOnce", function()
        local log = function()
            return {
                Q(1, 20), Q(2, 10), Q(3, 15, { tag = 81 }), Q(4, 12, { tag = 85 }),
                Q(5, 18, { tag = 62 }), Q(6, 14, { tag = 88 }), Q(7, 16, { tag = 89 }),
                Q(8, 11, { tag = 1 }), Q(9, 25),
            }
        end

        it("tracks every log quest except dungeon and raid quests, ascending", function()
            Make({ log = log() })
            w.qs.SortOnce()
            assert.same({ 2, 8, 1, 9 }, w.watches)
            assert.matches("tracking 4 quest%(s%), lowest level", w.last())
        end)

        it("tracks grey dungeon and raid quests, but not green ones", function()
            Make({ log = { Q(1, 28), Q(2, 21, { tag = 81 }), Q(3, 22, { tag = 81 }), Q(4, 10, { tag = 62 }), Q(5, 12) },
                playerLevel = 30, greenRange = 8 })
            w.qs.SortOnce()
            assert.same({ 4, 5, 2, 1 }, w.watches)
            assert.matches("Dungeon and raid quests left out unless grey%.", w.last())
        end)

        it("leaves out a dungeon quest the game gives no rating", function()
            Make({ log = { Q(1, 28), Q(2, 5, { tag = 81, rating = false }), Q(3, 0, { tag = 81, rating = false }) },
                playerLevel = 30, greenRange = 8 })
            w.qs.SortOnce()
            assert.same({ 1 }, w.watches)
            assert.equal(1, #w.messages)
            assert.matches("Dungeon and raid quests left out unless grey%.", w.last())
        end)

        it("untracks a tracked dungeon quest", function()
            Make({ log = { Q(1, 20), Q(2, 10, { tag = 81 }), Q(3, 15) }, watches = { 2 } })
            w.qs.SortOnce()
            assert.same({ 3, 1 }, w.watches)
        end)

        it("tracks them descending", function()
            Make({ log = log(), order = "desc" })
            w.qs.SortOnce()
            assert.same({ 9, 1, 8, 2 }, w.watches)
        end)

        it("uses tag fallbacks when Enum is missing", function()
            Make({ log = log(), noEnum = true })
            w.qs.SortOnce()
            assert.same({ 2, 8, 1, 9 }, w.watches)
        end)

        it("with only dungeon quests prints and leaves watches alone", function()
            Make({ log = { Q(1, 10, { tag = 81 }), Q(2, 12, { tag = 62 }) }, watches = { 1 } })
            w.qs.SortOnce()
            assert.same({ 1 }, w.watches)
            assert.equal(0, w.adds + w.removes)
            assert.equal("no quests to track outside dungeons and raids.", w.last())
        end)

        it("over the watch cap keeps the lowest levels, ascending", function()
            Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20), Q(4, 40), Q(5, 15) }, cap = 3 })
            w.qs.SortOnce()
            assert.same({ 2, 5, 3 }, w.watches)
        end)

        it("over the watch cap keeps the lowest levels, descending", function()
            Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20), Q(4, 40), Q(5, 15) }, cap = 3, order = "desc" })
            w.qs.SortOnce()
            assert.same({ 3, 5, 2 }, w.watches)
        end)

        it("already tracking the right set in order makes no calls", function()
            Make({ log = { Q(1, 20), Q(2, 10) }, watches = { 2, 1 } })
            w.qs.SortOnce()
            assert.equal("already tracking those quests.", w.last())
            assert.equal(0, w.adds + w.removes)
        end)

        it("never tracks headers", function()
            Make({ log = { { title = "Zone", isHeader = true }, Q(1, 10) } })
            w.qs.SortOnce()
            assert.same({ 1 }, w.watches)
        end)

        it("in combat prints and changes nothing", function()
            Make({ log = log(), watches = { 1 }, combat = true })
            w.qs.SortOnce()
            assert.same({ 1 }, w.watches)
            assert.equal(0, w.adds + w.removes)
            assert.equal("can't change the tracker in combat.", w.last())
        end)
    end)

    describe("KeepEasy", function()
        it("tracks green and grey quests from the whole log, dungeons included", function()
            Make({ log = { Q(1, 25), Q(2, 28), Q(3, 20, { tag = 81 }), Q(4, 30), Q(5, 5) },
                playerLevel = 30, greenRange = 8 })
            w.qs.KeepEasy()
            assert.same({ 5, 3, 1 }, w.watches)
            assert.equal("tracking 3 green or grey quest(s).", w.last())
        end)

        it("leaves out quests 3 and 4 levels below the player, which the game shows yellow", function()
            Make({ log = { Q(1, 27), Q(2, 26), Q(3, 25) }, playerLevel = 30 })
            w.qs.KeepEasy()
            assert.same({ 3 }, w.watches)
        end)

        it("goes by the game's rating, not the level", function()
            Make({ log = { Q(1, 29, { rating = EASY }), Q(2, 28, { rating = TRIVIAL }), Q(3, 5, { rating = FAIR }),
                Q(4, 6, { rating = false }) }, playerLevel = 30 })
            w.qs.KeepEasy()
            assert.same({ 2, 1 }, w.watches)
        end)

        it("uses rating fallbacks when Enum is missing", function()
            Make({ log = { Q(1, 30), Q(2, 24), Q(3, 5) }, playerLevel = 30, greenRange = 8, noEnum = true })
            w.qs.KeepEasy()
            assert.same({ 3, 2 }, w.watches)
        end)

        it("untracks a quest that isn't green or grey", function()
            Make({ log = { Q(1, 10), Q(2, 30) }, watches = { 2 }, playerLevel = 30 })
            w.qs.KeepEasy()
            assert.same({ 1 }, w.watches)
        end)

        it("with none green tracks the five lowest", function()
            Make({ log = { Q(1, 35), Q(2, 31), Q(3, 33), Q(4, 29), Q(5, 32), Q(6, 34), Q(7, 30) }, playerLevel = 30 })
            w.qs.KeepEasy()
            assert.same({ 4, 7, 2, 5, 3 }, w.watches)
            assert.matches("no green or grey quests", w.last())
        end)

        it("with an empty log prints", function()
            Make({ log = {} })
            w.qs.KeepEasy()
            assert.equal("no quests in your log.", w.last())
            assert.equal(0, w.adds + w.removes)
        end)

        it("in combat prints and changes nothing", function()
            Make({ log = { Q(1, 5) }, combat = true })
            w.qs.KeepEasy()
            assert.same({}, w.watches)
            assert.equal("can't change the tracker in combat.", w.last())
        end)
    end)

    describe("partial tracking", function()
        it("keeps the quests the game took when it refuses some", function()
            Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3 }, refuseAfter = 2 })
            w.qs.SortOnce()
            assert.same({ 1, 2 }, w.watches)
            assert.matches("tracking 2 quest%(s%).*wouldn't track the other 1%.", w.last())
        end)

        it("counts only the wanted quests the game took, not a quest it tracked instead", function()
            -- the watch count stays at 3, so a count check would call all 3 taken
            Make({ log = { Q(1, 5), Q(2, 6), Q(3, 7), Q(9, 40) }, refuseOnce = 3, alsoAdds = { [1] = 9 },
                playerLevel = 30 })
            w.qs.KeepEasy()
            assert.same({ 1, 9, 2 }, w.watches)
            assert.equal("tracking 2 green or grey quest(s). The game wouldn't track the other 1.", w.last())
        end)

        it("keeps the partial result rather than undoing it", function()
            Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3 }, refuseOnce = 2 })
            w.qs.SortOnce()
            assert.same({ 1, 3 }, w.watches)
            assert.equal(1, w.removes) -- only the original watch was removed
            assert.matches("tracking 2 quest%(s%).*wouldn't track the other 1%.", w.last())
        end)

        it("doesn't pause automatic sorting", function()
            Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3 }, refuseAfter = 2, enabled = true })
            w.qs.SortOnce()
            w.watches = { 2, 1 }
            w.onEvent()
            assert.same({ 1, 2 }, w.watches)
        end)
    end)

    describe("AutoSort", function()
        it("reorders only tracked quests", function()
            Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20) }, watches = { 1, 3 }, enabled = true })
            w.onEvent()
            assert.same({ 3, 1 }, w.watches)
        end)

        it("does nothing while sorting is off", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 } })
            w.onEvent()
            assert.same({ 1, 3 }, w.watches)
        end)

        it("waits for combat to end", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, enabled = true, combat = true })
            w.onEvent()
            assert.same({ 1, 3 }, w.watches)
            w.combat = false
            w.afterCombat()
            assert.same({ 3, 1 }, w.watches)
        end)

        it("puts the order back and pauses when the game refuses a re-add", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, refuseOnce = 1 })
            w.db.enabled = true
            w.onEvent()
            assert.same({ 1, 3 }, w.watches)
            assert.matches("sorting paused", w.last())
            w.reset()
            w.onEvent()
            assert.equal(0, w.adds + w.removes)
        end)

        it("puts the order back and pauses when the game keeps the quests in another order", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, byID = true })
            w.db.enabled = true
            w.onEvent()
            assert.same({ 1, 3 }, w.watches)
            assert.matches("wouldn't keep the sorted order; sorting paused", w.last())
            w.reset()
            w.onEvent()
            assert.equal(0, w.adds + w.removes)
        end)

        it("pauses after MAX_PASSES when the order never settles", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, enabled = true })
            -- setup's Resume already ran pass 1; two more reach MAX_PASSES
            for _ = 1, 2 do
                w.watches = { 1, 3 } -- the game undoes the order
                w.onEvent()
            end
            w.watches = { 1, 3 }
            w.reset()
            w.onEvent()
            assert.matches("keeps changing the tracker order back", w.last())
            assert.equal(0, w.adds + w.removes)
            w.onEvent()
            assert.same({ 1, 3 }, w.watches)
        end)
    end)
end)

describe("QuestSort details", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    it("never tracks hidden, task or bounty entries", function()
        w = Setup({ log = { Q(1, 10, { isHidden = true }), Q(2, 11, { isTask = true }),
            Q(3, 12, { isBounty = true }), Q(4, 13) } })
        w.qs.SortOnce()
        assert.same({ 4 }, w.watches)
    end)

    it("SortOnce sorts by difficulty level", function()
        w = Setup({ log = { Q(1, 10, { diff = 20 }), Q(2, 15, { diff = 12 }), Q(3, 18) } })
        w.qs.SortOnce()
        assert.same({ 2, 3, 1 }, w.watches)
    end)

    it("SortOnce over the cap drops the highest difficulty levels", function()
        w = Setup({ log = { Q(1, 10, { diff = 20 }), Q(2, 15, { diff = 12 }), Q(3, 18) }, cap = 2 })
        w.qs.SortOnce()
        assert.same({ 2, 3 }, w.watches)
    end)

    it("AutoSort sorts by difficulty level", function()
        w = Setup({ log = { Q(1, 10, { diff = 20 }), Q(2, 15, { diff = 12 }) }, watches = { 1, 2 },
            enabled = true })
        w.onEvent()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("KeepEasy fallback ranks by difficulty level", function()
        w = Setup({ log = { Q(1, 31, { diff = 40 }), Q(2, 40, { diff = 31 }) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("KeepEasy judges green by difficulty level", function()
        w = Setup({ log = { Q(1, 20, { diff = 30 }), Q(2, 30, { diff = 20 }) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2 }, w.watches)
    end)

    it("leaves room in the cap for untouched hidden watches", function()
        w = Setup({ log = { Q(1, 10), Q(2, 20), Q(3, 30), Q(9, 5, { isHidden = true }) }, watches = { 9 }, cap = 3 })
        w.qs.SortOnce()
        assert.same({ 9, 1, 2 }, w.watches)
    end)

    it("with hidden watches filling the cap prints and changes nothing", function()
        w = Setup({ log = { Q(1, 10), Q(8, 5, { isHidden = true }), Q(9, 5, { isHidden = true }) },
            watches = { 8, 9 }, cap = 2 })
        w.qs.SortOnce()
        assert.same({ 8, 9 }, w.watches)
        assert.equal(0, w.adds + w.removes)
        assert.equal("no room in the tracker: other tracked quests fill it.", w.last())
    end)

    it("prints when the watch list can't be read", function()
        w = Setup({ log = { Q(1, 10) } })
        w.api.GetNumQuestWatches = function() error("boom") end
        w.qs.SortOnce()
        assert.matches("couldn't read the quest log: .*boom", w.last())
    end)

    it("prints when a tracker call fails", function()
        w = Setup({ log = { Q(1, 10) } })
        w.api.AddQuestWatch = function() error("boom") end
        w.qs.SortOnce()
        assert.matches("couldn't update the tracker: .*boom", w.last())
    end)

    it("puts the original watches back when a tracker call fails partway", function()
        w = Setup({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3, 2 } })
        local add, failed = w.api.AddQuestWatch, false
        w.api.AddQuestWatch = function(id)
            if id == 2 and not failed then failed = true error("boom") end
            return add(id)
        end
        w.qs.SortOnce()
        assert.same({ 3, 2 }, w.watches)
        assert.matches("couldn't update the tracker: .*boom", w.last())
    end)

    it("breaks a full tie by quest ID as a number", function()
        w = Setup({ log = { Q(10, 10, { title = "Same" }), Q(9, 10, { title = "Same" }) } })
        w.qs.SortOnce()
        assert.same({ 9, 10 }, w.watches)
    end)

    it("prints when the watches can't be read back after the swap", function()
        w = Setup({ log = { Q(1, 10), Q(2, 20) } })
        local count = w.api.GetNumQuestWatches
        w.api.GetNumQuestWatches = function()
            if w.adds > 0 then error("boom") end
            return count()
        end
        w.qs.SortOnce()
        assert.same({ 1, 2 }, w.watches)
        assert.matches("updated the tracker, but couldn't read it back: .*boom", w.last())
    end)

    it("prints when a quest tag can't be read", function()
        w = Setup({ log = { Q(1, 10) }, watches = { 1 } })
        w.api.GetQuestTagInfo = function() error("boom") end
        w.qs.SortOnce()
        assert.same({ 1 }, w.watches)
        assert.matches("couldn't read the quest log: .*boom", w.last())
    end)

    it("AutoSort reorders around a hidden watch and leaves it in place", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 9, 1, 3 },
            enabled = true })
        w.onEvent()
        assert.same({ 9, 3, 1 }, w.watches)
    end)

    it("a hidden quest the game tracks during a sort doesn't count as taken", function()
        w = Setup({ log = { Q(1, 10), Q(2, 20), Q(9, 5, { isHidden = true }) }, refuseOnce = 2,
            alsoAdds = { [1] = 9 } })
        w.qs.SortOnce()
        assert.same({ 1, 9 }, w.watches)
        assert.matches("tracking 1 quest%(s%).*wouldn't track the other 1%.", w.last())
    end)

    it("AutoSort ignores a hidden quest the game tracks during the reorder", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 1, 3 },
            alsoAdds = { [1] = 9 }, enabled = true })
        w.onEvent()
        assert.same({ 3, 1, 9 }, w.watches)
        assert.is_nil(w.last())
    end)

    it("AutoSort catches a reorder around a hidden watch, which a count can't see", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 9, 1, 3 },
            byID = true })
        w.db.enabled = true
        w.onEvent()
        assert.same({ 1, 3, 9 }, w.watches)
        assert.matches("wouldn't keep the sorted order; sorting paused", w.last())
    end)

    it("AutoSort rollback with a hidden watch puts the old order back", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 9, 1, 3 },
            refuseOnce = 1 })
        w.db.enabled = true
        w.onEvent()
        assert.same({ 9, 1, 3 }, w.watches)
        assert.matches("sorting paused", w.last())
    end)

    it("SortOnce takes the game's word on grey over the level range", function()
        w = Setup({ log = { Q(1, 28), Q(2, 25, { tag = 81, rating = TRIVIAL }), Q(3, 5, { tag = 81, rating = FAIR }) },
            playerLevel = 30, greenRange = 8 })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("prints when a quest's rating can't be read", function()
        w = Setup({ log = { Q(1, 10, { rating = TRIVIAL }) }, watches = { 1 } })
        w.failRating = true
        w.qs.KeepEasy()
        assert.same({ 1 }, w.watches)
        assert.matches("couldn't read the quest log: .*boom", w.last())
    end)

    it("KeepEasy fallback ranks by plain level where the game gives no scaled one", function()
        w = Setup({ log = { Q(1, 35, { diff = false }), Q(2, 31, { diff = false }) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("tracks quests under a collapsed header", function()
        w = Setup({ log = { H("Zone", true), Q(1, 20), H("Other"), Q(2, 10), H("Far", true), Q(3, 15) } })
        w.qs.SortOnce()
        assert.same({ 2, 3, 1 }, w.watches)
    end)

    it("never tracks a log entry with no quest ID", function()
        w = Setup({ log = { H("Zone"), Q(1, 20), { title = "No ID", level = 5 }, Q(2, 10) } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.matches("^tracking 2 quest%(s%)", w.last())
    end)

    it("AutoSort finds each quest where it is now when the log moves during a sort", function()
        local log = { H("Zone"), Q(1, 20), Q(2, 10), Q(3, 15) }
        w = Setup({ log = log, watches = { 1, 2, 3 } })
        local remove, moved = w.api.RemoveQuestWatch, false
        w.api.RemoveQuestWatch = function(id)
            remove(id)
            if not moved then moved = true table.insert(log, 2, Q(7, 12)) end -- every quest below shifts down one
        end
        w.db.enabled = true
        w.onEvent()
        assert.same({ 2, 3, 1 }, w.watches)
        assert.is_nil(w.last())
    end)
end)

-- The quest API adapter, driven through SortOnce (the whole log), the watch cap
-- (watches the module doesn't own still take slots) and AutoSort (which checks the
-- owned watches, in watch order, after reordering them).
describe("QuestSort quest API", function()
    local w
    local function Make(opts) w = Setup(opts) return w end
    after_each(function() if w then w.restore() w = nil end end)

    it("reads each log quest's ID, level and title, headers left out", function()
        -- diff = false: no scaled level, so the order comes from the log level;
        -- the title breaks the tie and the quest ID finds the dungeon tag
        local function L(id, level, extra)
            extra = extra or {}
            extra.diff = false
            return Q(id, level, extra)
        end
        Make({ log = { H("Zone"), L(1, 20), L(2, 10), L(3, 10, { title = "A" }), L(4, 5, { tag = 81 }) } })
        w.qs.SortOnce()
        assert.same({ 3, 2, 1 }, w.watches)
    end)

    it("counts no other watches against the cap when every watch is a log quest", function()
        Make({ log = { Q(1, 20), Q(2, 10), Q(3, 15) }, watches = { 3, 1 }, cap = 3 })
        w.qs.SortOnce()
        assert.same({ 2, 3, 1 }, w.watches)
        assert.equal(2, w.removes)
    end)

    it("leaves a watch whose quest isn't in the log in place, taking a cap slot", function()
        Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 2, 50, 1 }, cap = 3 })
        w.qs.SortOnce()
        assert.same({ 50, 1, 2 }, w.watches)
        assert.equal(1, w.removes) -- quest 1 is already first of the two
    end)

    it("AutoSort checks the owned watches in watch order, past one it can't read", function()
        Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 50, 3 }, enabled = true })
        assert.same({ 50, 3, 1 }, w.watches)
        assert.is_nil(w.last())
    end)
end)

describe("QuestSort quest API, watches it leaves alone", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    -- Leaving hidden, task and bounty quests out of the log: "never tracks hidden,
    -- task or bounty entries" above.

    it("hidden, task and bounty watches take cap slots", function()
        w = Setup({ log = { Q(1, 10, { isHidden = true }), Q(2, 11, { isTask = true }),
            Q(3, 12, { isBounty = true }), Q(4, 13), Q(5, 14), Q(6, 15) }, watches = { 1, 4, 2, 3 }, cap = 5 })
        w.qs.SortOnce()
        assert.same({ 1, 4, 2, 3, 5 }, w.watches)
        assert.equal(0, w.removes) -- quest 4 is already first of the two
        assert.matches("^tracking 2 quest%(s%)", w.last())
        assert.is_nil(w.last():find("wouldn't", 1, true))
    end)

    it("AutoSort checks the owned watches past hidden, task and bounty watches", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(7, 5, { isHidden = true }), Q(8, 5, { isTask = true }),
            Q(9, 5, { isBounty = true }) }, watches = { 7, 1, 8, 3, 9 }, enabled = true })
        assert.same({ 7, 8, 3, 9, 1 }, w.watches)
        assert.is_nil(w.last())
    end)
end)

describe("QuestSort on a client without the quest API", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    for _, missing in ipairs({ "C_QuestLog", "C_PlayerInfo", "GetNumQuestWatches", "GetInfo", "GetQuestTagInfo" }) do
        it("is unsupported and does nothing without " .. missing, function()
            w = Setup({ log = { Q(1, 20), Q(2, 10) }, watches = { 1, 2 }, enabled = true, missing = missing })
            assert.equal("unsupported", w.initResult)
            assert.equal(0, w.setupMessages)
            assert.equal(0, w.frames) -- no Sort button
            assert.same({}, w.registered)
            w.fire("QUEST_ACCEPTED")
            assert.equal(0, #w.messages)
            assert.is_true(w.qs.GetSettings().enabled) -- kept for a client that can sort
            assert.same({ 1, 2 }, w.watches)
            assert.equal(0, w.calls)
        end)
    end
end)

describe("QuestSort moving few quests", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    local function Log() return { Q(1, 10), Q(2, 20), Q(3, 30), Q(4, 40) } end

    it("moves only the quests after the ones already in order", function()
        w = Setup({ log = Log(), watches = { 4, 1, 2, 3 }, enabled = true })
        assert.same({ 1, 2, 3, 4 }, w.watches)
        assert.same({ 1, 1 }, { w.removes, w.adds })
    end)

    it("removes nothing when the new quests belong at the end", function()
        w = Setup({ log = Log(), watches = { 1, 2 } })
        w.qs.SortOnce()
        assert.same({ 1, 2, 3, 4 }, w.watches)
        assert.same({ 0, 2 }, { w.removes, w.adds })
    end)

    it("moves every quest when a new one belongs first", function()
        w = Setup({ log = Log(), watches = { 2, 3, 4 } })
        w.qs.SortOnce()
        assert.same({ 1, 2, 3, 4 }, w.watches)
        assert.same({ 3, 4 }, { w.removes, w.adds })
    end)
end)

describe("QuestSort waypoint", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    -- Sorting moves quest 1 and keeps quest 2.
    local function Make(events, extra)
        local opts = { log = { Q(1, 30), Q(2, 20) }, watches = { 1, 2 }, waypoint = 1, events = events }
        for k, v in pairs(extra or {}) do opts[k] = v end
        w = Setup(opts)
    end

    for name, events in pairs({ ["during the call"] = "now", ["on the next frame"] = 0, ["later"] = 0.3 }) do
        describe("with the watch events " .. name, function()
            it("comes back after a manual sort, with automatic sorting off", function()
                Make(events)
                w.qs.SortOnce()
                w.clock.Advance(5)
                assert.same({ 2, 1 }, w.watches)
                assert.equal(1, w.super.quest)
                assert.equal(1, w.super.sets)
            end)

            it("comes back after KeepEasy", function()
                Make(events, { playerLevel = 60 })
                w.qs.KeepEasy()
                w.clock.Advance(5)
                assert.same({ 2, 1 }, w.watches)
                assert.equal(1, w.super.quest)
            end)

            it("comes back after an automatic sort", function()
                Make(events, { enabled = true })
                w.clock.Advance(5)
                assert.same({ 2, 1 }, w.watches)
                assert.equal(1, w.super.quest)
                assert.equal(1, w.removes) -- the sort's own events don't move anything again
            end)

            it("comes back when the game refuses the order", function()
                Make(events, { enabled = true, refuseOnce = 1 })
                w.clock.Advance(5)
                assert.same({ 1, 2 }, w.watches)
                assert.matches("sorting paused", w.last())
                assert.equal(1, w.super.quest)
            end)

            it("comes back when a tracker call fails partway", function()
                Make(events)
                local add, failed = w.api.AddQuestWatch, false
                w.api.AddQuestWatch = function(id)
                    if not failed then failed = true error("boom") end
                    return add(id)
                end
                w.qs.SortOnce()
                w.clock.Advance(5)
                assert.matches("couldn't update the tracker", w.last())
                assert.equal(1, w.super.quest)
            end)

            it("stays cleared when its quest is no longer wanted", function()
                Make(events, { log = { Q(1, 30, { tag = 81 }), Q(2, 20) } })
                w.qs.SortOnce()
                w.clock.Advance(5)
                assert.same({ 2 }, w.watches)
                assert.equal(0, w.super.quest)
                assert.equal(0, w.super.sets)
            end)

            it("isn't touched when its quest doesn't move", function()
                Make(events, { waypoint = 2 })
                w.qs.SortOnce()
                w.clock.Advance(5)
                assert.equal(2, w.super.quest)
                assert.equal(0, w.super.sets)
            end)

            for _, kind in ipairs({ 2, "userWaypoint", "content", "mapPin", "vignette" }) do
                it("doesn't replace a newer choice: " .. kind, function()
                    Make(events)
                    w.qs.SortOnce()
                    w.follow(kind)
                    w.clock.Advance(5)
                    assert.equal(kind == 2 and 2 or 0, w.super.quest)
                    assert.equal(0, w.super.sets)
                end)
            end

            it("waits for the end of a combat that starts first", function()
                Make(events)
                w.qs.SortOnce()
                w.combat = true
                w.clock.Advance(5)
                assert.equal(0, w.super.sets)
                w.combat = false
                w.afterCombat()
                assert.equal(1, w.super.quest)
            end)
        end)
    end

    it("doesn't come back when the player followed something else and stopped", function()
        Make("now")
        w.qs.SortOnce()
        w.follow(2)
        w.follow(0)
        w.clock.Advance(5)
        assert.equal(0, w.super.quest)
    end)

    it("is left to the player once the guard has ended", function()
        Make("now")
        w.qs.SortOnce()
        w.clock.Advance(5)
        w.api.RemoveQuestWatch(1)
        w.api.AddQuestWatch(1)
        w.clock.Advance(5)
        assert.equal(0, w.super.quest)
    end)

    it("doesn't come back when the player untracks the quest right after the sort", function()
        Make("now")
        w.qs.SortOnce()
        w.clock.Advance(0)
        assert.equal(1, w.super.quest)
        w.api.RemoveQuestWatch(1)
        w.clock.Advance(5)
        assert.equal(0, w.super.quest)
    end)

    it("doesn't stop a sort when it can't be read", function()
        Make("now")
        _G.C_SuperTrack.GetSuperTrackedQuestID = function() error("boom") end
        w.super.quest = 0
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
    end)
end)

describe("QuestSort manual actions", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    local function Five() return { Q(1, 30), Q(2, 10), Q(3, 20), Q(4, 40), Q(5, 15) } end

    it("say how many quests the cap left out", function()
        w = Setup({ log = Five(), cap = 3 })
        w.qs.SortOnce()
        assert.equal("tracking 3 quest(s), lowest level at the top. Dungeon and raid quests left out unless grey."
            .. " Highest levels left out: 2.", w.last())
        w.qs.SortOnce()
        assert.equal("already tracking those quests. Highest levels left out: 2.", w.last())
    end)

    it("say both what the game refused and what the cap left out", function()
        w = Setup({ log = Five(), cap = 3, refuseOnce = 5, playerLevel = 60 })
        w.qs.KeepEasy()
        assert.equal("tracking 2 green or grey quest(s). The game wouldn't track the other 1."
            .. " Highest levels left out: 2.", w.last())
    end)

    it("KeepEasy's limit of five isn't counted as left out, but a lower cap is", function()
        local log = { Q(1, 31), Q(2, 32), Q(3, 33), Q(4, 34), Q(5, 35), Q(6, 36), Q(7, 37) }
        w = Setup({ log = log, cap = 6 })
        w.qs.KeepEasy()
        assert.equal("no green or grey quests in your log. Tracking the 5 lowest-level quest(s).", w.last())
        w.restore()
        w = Setup({ log = log, cap = 3 })
        w.qs.KeepEasy()
        assert.equal("no green or grey quests in your log. Tracking the 3 lowest-level quest(s)."
            .. " Highest levels left out: 2.", w.last())
    end)

    for _, action in ipairs({ "SortOnce", "KeepEasy" }) do
        it(action .. " clears a pause", function()
            w = Setup({ log = { Q(1, 20), Q(2, 10) }, watches = { 1, 2 }, refuseOnce = 1, enabled = true })
            assert.same({ 1, 2 }, w.watches) -- refused, so paused
            w.qs[action]()
            w.watches = { 1, 2 }
            w.onEvent()
            assert.same({ 2, 1 }, w.watches)
        end)
    end
end)

describe("QuestSort commands", function()
    local w
    before_each(function() w = Setup({ log = { Q(1, 20), Q(2, 10) }, watches = { 1, 2 } }) end)
    after_each(function() w.restore() end)

    it("order low and high set the direction, whatever the case", function()
        w.command("order", "HIGH")
        assert.equal("desc", w.db.order)
        w.command("order", "low")
        assert.equal("asc", w.db.order)
    end)

    it("order alone flips the direction", function()
        w.command("order")
        assert.equal("desc", w.db.order)
        w.command("order")
        assert.equal("asc", w.db.order)
    end)

    it("an unknown order prints the usage and changes nothing", function()
        w.command("order", "sideways")
        assert.equal("asc", w.db.order)
        assert.is_truthy(w.last():find(w.qs.Usage, 1, true))
    end)

    it("no argument toggles sorting", function()
        w.command("")
        assert.is_true(w.db.enabled)
        assert.same({ 2, 1 }, w.watches)
        w.command("")
        assert.is_false(w.db.enabled)
    end)

    it("on and off set sorting, also when it already is", function()
        for _, case in ipairs({ { "on", true }, { "on", true }, { "off", false }, { "off", false } }) do
            w.command(case[1])
            assert.equal(case[2], w.db.enabled)
        end
    end)

    it("status prints the state and changes nothing", function()
        w.command("status")
        assert.is_truthy(w.last():find("off, ", 1, true))
        assert.is_false(w.db.enabled)
        assert.same({ 1, 2 }, w.watches)
        w.command("on")
        w.command("status")
        assert.is_truthy(w.last():find("on, ", 1, true))
        assert.is_true(w.db.enabled)
    end)

    it("an unknown word prints the usage and changes nothing", function()
        w.command("blocked")
        assert.is_false(w.db.enabled)
        assert.same({ 1, 2 }, w.watches)
        assert.is_truthy(w.last():find(w.qs.Usage, 1, true))
    end)

    it("sort sorts once, even while sorting is off", function()
        w.command("sort")
        assert.is_false(w.db.enabled)
        assert.same({ 2, 1 }, w.watches)
    end)

    it("the tracker button sorts on a left-click and tracks only easy quests on a right-click", function()
        local ui = helpers.FakeUI()
        local New = ui.New
        function ui.New(...)
            local widget = New(...)
            widget.GetFrameLevel = function() return 1 end
            widget.SetFrameLevel, widget.RegisterForClicks = function() end, function() end
            return widget
        end
        _G.CreateFrame = ui.CreateFrame
        w.addon.SetTooltip = function() end
        w.attach(ui.CreateFrame("Frame"))
        local button = ui.Find({ kind = "Button", text = "Sort" })[1]
        button:Fire("OnClick", "LeftButton")
        assert.same({ 2, 1 }, w.watches)
        assert.is_truthy(w.last():find("Dungeon and raid quests left out", 1, true))
        button:Fire("OnClick", "RightButton")
        assert.equal("already tracking those quests.", w.last())
    end)
end)

-- The decision alone, on plain tables.
describe("QuestSort.Choose", function()
    local w
    before_each(function() w = Setup({}) end)
    after_each(function() w.restore() end)

    local function Quest(id, level) return { questID = id, difficulty = level, title = "Q" .. id } end
    local function Any() return true end
    local function None() return false end
    local function Choose(fields, keep, fallback)
        local state = { log = { Quest(1, 30), Quest(2, 10), Quest(3, 20) }, watches = {}, otherWatches = 0, order = "asc" }
        for k, v in pairs(fields) do state[k] = v end
        local why, wanted, leftOut = w.qs.Choose(state, keep, fallback)
        local ids = {}
        for i, q in ipairs(wanted or {}) do ids[i] = q.questID end
        assert.equal(3, #state.log) -- a trim works on a copy
        return why, ids, leftOut
    end

    it("keeps what the filter accepts, in the order asked for", function()
        assert.same({ "kept", { 2, 3, 1 }, 0 }, { Choose({}, Any) })
        assert.same({ "kept", { 1, 3, 2 }, 0 }, { Choose({ order = "desc" }, Any) })
        assert.same({ "kept", { 3, 1 }, 0 }, { Choose({}, function(q) return q.difficulty > 10 end) })
    end)

    it("falls back to the lowest levels, or to nothing", function()
        assert.same({ "fallback", { 2, 3 }, 0 }, { Choose({}, None, 2) })
        assert.same({ "none", {} }, { Choose({}, None) })
    end)

    it("fits the cap around the other watches, and counts what that left out", function()
        assert.same({ "kept", { 2 }, 2 }, { Choose({ cap = 3, otherWatches = 2 }, Any) })
        assert.same({ "fallback", { 2 }, 1 }, { Choose({ cap = 1 }, None, 2) })
        assert.same({ "full", {} }, { Choose({ cap = 2, otherWatches = 3 }, Any) })
    end)

    it("says when the watches are already right", function()
        assert.same({ "same", { 2, 3 }, 1 }, { Choose({ cap = 2, watches = { Quest(2, 10), Quest(3, 20) } }, Any) })
    end)
end)

describe("QuestSort on levelling", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    it("sorts a moment after PLAYER_LEVEL_UP, once out of combat", function()
        local log = { Q(1, 10), Q(2, 20) }
        w = Setup({ log = log, watches = { 1, 2 }, enabled = true })
        w.combat = true
        w.fire("PLAYER_LEVEL_UP", 31)
        log[1].diff = 31 -- the scaled levels catch up after the event
        assert.is_nil(w.afterCombat)
        w.clock.Advance(1)
        assert.same({ 1, 2 }, w.watches)
        w.combat = false
        w.afterCombat()
        assert.same({ 2, 1 }, w.watches)
    end)
end)

describe("QuestSort saved settings", function()
    local w
    before_each(function() w = Setup({ log = {}, watches = {} }) end)
    after_each(function() w.restore() end)

    local function Load(saved)
        w.addon.InitializeQuestSort(saved)
        assert.equal(saved, w.qs.GetSettings())
        return saved
    end

    it("go back to the default when they hold something else", function()
        for _, bad in ipairs({ "yes", 1, {} }) do
            assert.same({ enabled = false, order = "asc" }, Load({ enabled = bad, order = bad }))
        end
    end)

    it("come out unchanged when good", function()
        assert.same({ enabled = true, order = "desc" }, Load({ enabled = true, order = "desc" }))
        assert.same({ enabled = false, order = "asc" }, Load({ enabled = false, order = "asc" }))
    end)
end)
