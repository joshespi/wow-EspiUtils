-- Unit specs for QuestSort.lua, run with: busted spec/questsort_spec.lua
-- A fake quest log stands in for the WoW API, with a modern (C_QuestLog) stub set
-- and a Classic (global functions) one. QuestSort.lua is loaded fresh per test,
-- since it decides MODERN and the group tags at load.

local unpack = unpack or table.unpack -- luacheck: ignore 143
local helpers = require("helpers")

local GLOBALS = {
    "C_QuestLog", "Constants", "Enum", "UnitLevel", "InCombatLockdown", "CreateFrame",
    "GetQuestLogTitle", "GetNumQuestLogEntries", "GetNumQuestWatches", "GetQuestIndexForWatch",
    "AddQuestWatch", "RemoveQuestWatch", "GetQuestTagInfo", "MAX_WATCHABLE_QUESTS", "unpack",
    "ExpandQuestHeader", "CollapseQuestHeader", "GetQuestGreenRange", "UnitQuestTrivialLevelRange", "C_PlayerInfo",
}

-- quest: { id, level, title, tag, diff, isHeader, collapsed, isHidden, isTask, isBounty }
-- (modern: diff is the scaled level, defaulting to level; false means the client gives none)
-- opts: classic, log (quests and headers; on classic the log loop doesn't see the
-- quests under a collapsed header, and indexes count only the entries it sees),
-- watches (quest IDs), cap, refuseAfter (adds refused once this many watches
-- exist), refuseOnce (quest ID whose next add is refused), byID (the game keeps the watches in quest-ID order rather than add
-- order), playerLevel, greenRange (levels below the player before a quest is grey;
-- unset: the client doesn't say), trivial (modern: { [id] = true }, the quests the game
-- itself calls grey), combat, noEnum, noTags (classic: no tag API),
-- alsoAdds ({ [id] = otherID }: adding id also tracks otherID, as the game may
-- auto-track a quest), partialCQ (classic: a C_QuestLog with only some quest-ID functions, as some
-- Classic clients have; calls to it are counted in w.cqCalls)
local function Setup(opts)
    local restoreGlobals = helpers.SaveGlobals(GLOBALS)

    local log = opts.log or {}
    local byID, indexOf = {}, {}
    for i, q in ipairs(log) do
        if q.id then byID[q.id], indexOf[q.id] = q, i end
    end
    local w = {
        watches = {}, -- quest IDs, in watch order
        adds = 0, removes = 0, messages = {}, combat = opts.combat or false,
    }
    for _, id in ipairs(opts.watches or {}) do w.watches[#w.watches + 1] = id end

    local function AddID(id)
        w.adds = w.adds + 1
        for _, x in ipairs(w.watches) do if x == id then return end end
        if opts.refuseOnce == id then opts.refuseOnce = nil return end
        if opts.refuseAfter and #w.watches >= opts.refuseAfter then return end
        w.watches[#w.watches + 1] = id
        local also = opts.alsoAdds and opts.alsoAdds[id]
        if also then w.watches[#w.watches + 1] = also end
        if opts.byID then table.sort(w.watches) end
    end
    local function RemoveID(id)
        w.removes = w.removes + 1
        for i, x in ipairs(w.watches) do
            if x == id then table.remove(w.watches, i) return end
        end
    end

    _G.unpack = unpack
    _G.UnitLevel = function() return opts.playerLevel or 30 end
    _G.InCombatLockdown = function() return w.combat end
    local greenRange = opts.greenRange and function() return opts.greenRange end
    _G.UnitQuestTrivialLevelRange = not opts.classic and greenRange or nil
    _G.GetQuestGreenRange = opts.classic and greenRange or nil
    _G.C_PlayerInfo = opts.trivial and {
        GetContentDifficultyQuestForPlayer = function(id) return opts.trivial[id] and 0 or 2 end,
    } or nil
    _G.CreateFrame = function()
        local f = {}
        function f:SetScript(_, fn) w.onEvent = fn end
        function f.RegisterEvent() end
        function f.UnregisterEvent() end
        return f
    end
    _G.MAX_WATCHABLE_QUESTS = nil
    _G.Constants = nil
    if opts.noEnum then
        _G.Enum = nil
    else
        _G.Enum = { QuestTag = { Dungeon = 81, Heroic = 85, Raid = 62, Raid10 = 88, Raid25 = 89 }, RelativeContentDifficulty = { Trivial = 0 } }
    end

    local function TagOf(id) local q = byID[id] return q and q.tag end

    if opts.classic then
        -- the entries the Classic log loop sees, in log index order
        local function Visible()
            local list, hidden = {}, false
            for _, q in ipairs(log) do
                if q.isHeader then
                    hidden = q.collapsed
                    list[#list + 1] = q
                elseif not hidden then
                    list[#list + 1] = q
                end
            end
            return list
        end
        local function IndexOf(id)
            for i, q in ipairs(Visible()) do if q.id == id then return i end end
        end
        local function At(index) return assert(Visible()[index], "no log entry " .. tostring(index)) end
        w.expands = 0
        _G.C_QuestLog = nil
        w.cqCalls = 0
        if opts.partialCQ then
            local function Count() w.cqCalls = w.cqCalls + 1 end
            _G.C_QuestLog = { AddQuestWatch = Count, RemoveQuestWatch = Count,
                GetNumQuestWatches = function() Count() return #w.watches end }
        end
        _G.MAX_WATCHABLE_QUESTS = opts.cap
        _G.GetNumQuestLogEntries = function() return #Visible() end
        _G.GetQuestLogTitle = function(i)
            local q = Visible()[i]
            if not q then return end
            return q.title, q.level, nil, q.isHeader, q.isHeader and q.collapsed or nil, nil, nil, q.id
        end
        _G.GetNumQuestWatches = function() return #w.watches end
        _G.GetQuestIndexForWatch = function(i) return IndexOf(w.watches[i]) end
        _G.AddQuestWatch = function(index) AddID(At(index).id) end
        _G.RemoveQuestWatch = function(index) RemoveID(At(index).id) end
        _G.ExpandQuestHeader = function(index)
            w.expands = w.expands + 1
            if index == 0 then
                for _, q in ipairs(log) do if q.isHeader then q.collapsed = nil end end
            else
                At(index).collapsed = nil
            end
        end
        w.collapses = 0
        _G.CollapseQuestHeader = function(index)
            w.collapses = w.collapses + 1
            local q = At(index)
            assert(q.isHeader, "collapsing a non-header entry " .. tostring(index))
            q.collapsed = true
        end
        _G.GetQuestTagInfo = not opts.noTags and function(id) return TagOf(id) end or nil
    else
        _G.GetQuestLogTitle, _G.GetNumQuestLogEntries, _G.GetQuestIndexForWatch = nil, nil, nil
        _G.GetNumQuestWatches, _G.AddQuestWatch, _G.RemoveQuestWatch, _G.GetQuestTagInfo = nil, nil, nil, nil
        _G.ExpandQuestHeader, _G.CollapseQuestHeader = nil, nil
        if opts.cap then _G.Constants = { QuestWatchConsts = { MAX_QUEST_WATCHES = opts.cap } } end
        _G.C_QuestLog = {
            GetNumQuestLogEntries = function() return #log end,
            GetInfo = function(i)
                local q = log[i]
                if not q then return end
                return { questID = q.id, level = q.level, title = q.title, isHeader = q.isHeader,
                    isHidden = q.isHidden, isTask = q.isTask, isBounty = q.isBounty }
            end,
            GetNumQuestWatches = function() return #w.watches end,
            GetQuestIDForQuestWatchIndex = function(i) return w.watches[i] end,
            GetLogIndexForQuestID = function(id) return indexOf[id] end,
            AddQuestWatch = AddID,
            RemoveQuestWatch = RemoveID,
            GetQuestTagInfo = function(id) local t = TagOf(id) return t and { tagID = t } end,
            GetQuestDifficultyLevel = function(id)
                local q = byID[id]
                if q and q.diff ~= false then return q.diff or q.level end
            end,
        }
        w.api = _G.C_QuestLog -- tests swap functions in to make calls fail
    end

    local addon = helpers.FakeAddon({
        Debounce = function(fn) return fn end,
        AfterCombat = function(_, fn) w.afterCombat = fn end,
        WhenFrame = function() end,
    })
    w.messages = addon.messages
    function w.clearMessages()
        for i = #w.messages, 1, -1 do w.messages[i] = nil end
    end

    local chunk = assert(loadfile("QuestSort.lua"))
    chunk("EspiUtils", addon)
    w.settings = { questSort = { enabled = opts.enabled or false, order = opts.order or "asc" } }
    addon.InitializeQuestSort(w.settings)
    w.qs = addon.QuestSort
    w.db = w.settings.questSort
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

-- a quest log header; collapsed hides the quests under it on classic
local function H(title, collapsed)
    return { title = title, isHeader = true, collapsed = collapsed }
end

local function Q(id, level, extra)
    local q = { id = id, level = level, title = "Q" .. id }
    for k, v in pairs(extra or {}) do q[k] = v end
    return q
end

for _, flavor in ipairs({ "modern", "classic" }) do
    local classic = flavor == "classic"
    describe("QuestSort (" .. flavor .. ")", function()
        local w
        local function Make(opts) opts.classic = classic w = Setup(opts) return w end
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

            it("leaves out grey dungeon quests when the client can't tell grey, and doesn't claim otherwise", function()
                Make({ log = { Q(1, 28), Q(2, 5, { tag = 81 }) }, playerLevel = 30 })
                w.qs.SortOnce()
                assert.same({ 1 }, w.watches)
                assert.matches("Dungeon and raid quests left out%.", w.last())
            end)

            it("doesn't take a dungeon quest with no level for grey", function()
                Make({ log = { Q(1, 28), Q(2, 0, { tag = 81 }) }, playerLevel = 30, greenRange = 8 })
                w.qs.SortOnce()
                assert.same({ 1 }, w.watches)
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
                Make({ log = { Q(1, 27), Q(2, 28), Q(3, 20, { tag = 81 }), Q(4, 30), Q(5, 5) }, playerLevel = 30 })
                w.qs.KeepEasy()
                assert.same({ 5, 3, 1 }, w.watches)
                assert.equal("tracking 3 green or grey quest(s).", w.last())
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
end

describe("QuestSort (modern only)", function()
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
            alsoAdds = { [3] = 9 }, enabled = true })
        w.onEvent()
        assert.same({ 3, 9, 1 }, w.watches)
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
        w = Setup({ log = { Q(1, 28), Q(2, 25, { tag = 81 }), Q(3, 5, { tag = 81 }) },
            playerLevel = 30, greenRange = 8, trivial = { [2] = true } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
    end)
end)


describe("QuestSort (classic only)", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    it("SortOnce tracks quests under collapsed headers and collapses them again", function()
        local zone, other, far = H("Zone", true), H("Other"), H("Far", true)
        w = Setup({ classic = true, log = { zone, Q(1, 20), other, Q(2, 10), far, Q(3, 15) } })
        w.qs.SortOnce()
        assert.same({ 2, 3, 1 }, w.watches)
        assert.equal(1, w.expands)
        assert.is_true(zone.collapsed)
        assert.is_nil(other.collapsed)
        assert.is_true(far.collapsed)
    end)

    it("SortOnce replaces a tracked quest under a collapsed header", function()
        local zone = H("Zone", true)
        w = Setup({ classic = true, log = { H("Other"), Q(1, 20), zone, Q(2, 10, { tag = 81 }), Q(3, 15) },
            watches = { 2 } })
        w.qs.SortOnce()
        assert.same({ 3, 1 }, w.watches)
        assert.is_true(zone.collapsed)
    end)

    it("KeepEasy tracks a green quest under a collapsed header", function()
        local zone = H("Zone", true)
        w = Setup({ classic = true, log = { H("Other"), Q(1, 30), zone, Q(2, 10) }, watches = { 1 },
            playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2 }, w.watches)
        assert.is_true(zone.collapsed)
    end)

    it("leaves the log alone with no collapsed headers", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), Q(2, 10) } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.equal(0, w.expands)
    end)

    it("AutoSort doesn't expand headers", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), Q(2, 10), H("Far", true), Q(3, 5) },
            watches = { 1, 2 }, enabled = true })
        w.onEvent()
        assert.same({ 2, 1 }, w.watches)
        assert.equal(0, w.expands)
    end)

    it("watch calls stay off a partial C_QuestLog", function()
        w = Setup({ classic = true, partialCQ = true, log = { Q(1, 20), Q(2, 10) }, watches = { 1 } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.equal(0, w.cqCalls)
    end)

    it("SortOnce says when quest tags are unknown", function()
        w = Setup({ classic = true, noTags = true, log = { Q(1, 20, { tag = 81 }), Q(2, 10) } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.matches("doesn't say which quests are dungeon or raid", w.messages[1])
        assert.matches("tracking 2 quest", w.last())
        assert.is_nil(w.last():find("left out", 1, true))
    end)

    it("SortOnce says dungeon and raid quests were left out when tags are known", function()
        w = Setup({ classic = true, log = { Q(1, 20, { tag = 81 }), Q(2, 10) } })
        w.qs.SortOnce()
        assert.same({ 2 }, w.watches)
        assert.equal(1, #w.messages)
        assert.matches("Dungeon and raid quests left out%.", w.last())
    end)

    it("KeepEasy fallback ranks by plain level", function()
        w = Setup({ classic = true, log = { Q(1, 35), Q(2, 31) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("collapses back headers that share a title by position, not by title", function()
        local first, middle, last = H("Zone", true), H("Zone"), H("Zone", true)
        w = Setup({ classic = true, log = { first, Q(1, 20), middle, Q(2, 10), last, Q(3, 15) } })
        w.qs.SortOnce()
        assert.same({ 2, 3, 1 }, w.watches)
        assert.is_true(first.collapsed)
        assert.is_nil(middle.collapsed)
        assert.is_true(last.collapsed)
        assert.equal(1, w.expands)
        assert.equal(2, w.collapses)
    end)

    it("AutoSort places a tracked quest under a collapsed header", function()
        local far = H("Far", true)
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), Q(2, 10), far, Q(3, 5) },
            watches = { 1, 3, 2 } })
        w.db.enabled = true
        w.onEvent()
        assert.same({ 3, 2, 1 }, w.watches)
        assert.is_nil(w.last())
        assert.is_true(far.collapsed)
        assert.equal(1, w.expands)
        assert.equal(1, w.collapses)
    end)

    it("SortOnce expands once across reading, removing and adding", function()
        local zone, far = H("Zone", true), H("Far", true)
        w = Setup({ classic = true, log = { zone, Q(1, 20), Q(4, 8), far, Q(2, 10), Q(3, 15) },
            watches = { 3, 1 } })
        w.qs.SortOnce()
        assert.same({ 4, 2, 3, 1 }, w.watches)
        assert.equal(1, w.expands)
        assert.equal(2, w.collapses)
        assert.is_true(zone.collapsed)
        assert.is_true(far.collapsed)
    end)

    it("KeepEasy removes a watch under a collapsed header and collapses it again", function()
        local zone = H("Zone", true)
        w = Setup({ classic = true, log = { H("Other"), Q(1, 10), zone, Q(2, 30) }, watches = { 2 },
            playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 1 }, w.watches)
        assert.is_true(zone.collapsed)
        assert.equal(1, w.expands)
    end)

    it("never tracks a log entry with no quest ID", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), { title = "No ID", level = 5 }, Q(2, 10) } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.matches("^tracking 2 quest%(s%)", w.last())
    end)

    it("works with the visible quests on a client with no header API", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), Q(2, 10), H("Far", true), Q(3, 5) } })
        _G.ExpandQuestHeader, _G.CollapseQuestHeader = nil, nil
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
        assert.equal(0, w.expands)
    end)

    it("collapses the headers back when an error escapes the window", function()
        local far = H("Far", true)
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), far, Q(3, 5) }, watches = { 1, 3 } })
        local indexForWatch = _G.GetQuestIndexForWatch
        _G.GetQuestIndexForWatch = function(i)
            if w.expands > 0 then error("boom") end
            return indexForWatch(i)
        end
        w.db.enabled = true
        local ok, err = pcall(w.onEvent)
        assert.is_false(ok)
        assert.matches("boom", err)
        assert.is_true(far.collapsed)
        assert.equal(1, w.collapses)
    end)

    it("surfaces an error from collapsing the headers back", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), H("Far", true), Q(3, 5) }, watches = { 1 } })
        _G.CollapseQuestHeader = function() error("collapse boom") end
        local ok, err = pcall(w.qs.SortOnce)
        assert.is_false(ok)
        assert.matches("collapse boom", err)
    end)

    it("reports the window's own error over one from collapsing back", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), H("Far", true), Q(3, 5) }, watches = { 1, 3 } })
        local indexForWatch = _G.GetQuestIndexForWatch
        _G.GetQuestIndexForWatch = function(i)
            if w.expands > 0 then error("window boom") end
            return indexForWatch(i)
        end
        _G.CollapseQuestHeader = function() error("collapse boom") end
        w.db.enabled = true
        local ok, err = pcall(w.onEvent)
        assert.is_false(ok)
        assert.matches("window boom", err)
    end)
end)

-- The quest API adapter, driven through SortOnce (the whole log), the watch cap
-- (watches the module doesn't own still take slots) and AutoSort (which checks the
-- owned watches, in watch order, after reordering them).
for _, flavor in ipairs({ "modern", "classic" }) do
    local classic = flavor == "classic"
    describe("QuestSort quest API (" .. flavor .. ")", function()
        local w
        local function Make(opts) opts.classic = classic w = Setup(opts) return w end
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
            assert.equal(2, w.removes)
        end)

        it("AutoSort checks the owned watches in watch order, past one it can't read", function()
            Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 50, 3 }, enabled = true })
            assert.same({ 50, 3, 1 }, w.watches)
            assert.is_nil(w.last())
        end)
    end)
end

describe("QuestSort quest API (modern only)", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    -- Leaving hidden, task and bounty quests out of the log: "never tracks hidden,
    -- task or bounty entries" above.

    it("hidden, task and bounty watches take cap slots", function()
        w = Setup({ log = { Q(1, 10, { isHidden = true }), Q(2, 11, { isTask = true }),
            Q(3, 12, { isBounty = true }), Q(4, 13), Q(5, 14), Q(6, 15) }, watches = { 1, 4, 2, 3 }, cap = 5 })
        w.qs.SortOnce()
        assert.same({ 1, 2, 3, 4, 5 }, w.watches)
        assert.equal(1, w.removes)
        assert.matches("^tracking 2 quest%(s%)", w.last())
        assert.is_nil(w.last():find("wouldn't", 1, true))
    end)

    it("AutoSort checks the owned watches past hidden, task and bounty watches", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(7, 5, { isHidden = true }), Q(8, 5, { isTask = true }),
            Q(9, 5, { isBounty = true }) }, watches = { 7, 1, 8, 3, 9 }, enabled = true })
        assert.same({ 7, 8, 9, 3, 1 }, w.watches)
        assert.is_nil(w.last())
    end)
end)

describe("QuestSort quest API (classic only)", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    -- Reading the whole log in one window (quests under collapsed headers, one
    -- expand, collapsed back) and leaving out entries with no quest ID: the
    -- SortOnce specs under "QuestSort (classic only)" above.

    -- A watch on the log entry with no quest ID: the fake keeps it as NOID in the
    -- watch list and maps it to that entry's index.
    local NOID = 99
    local function WatchNoID()
        local indexForWatch = _G.GetQuestIndexForWatch
        _G.GetQuestIndexForWatch = function(i)
            if w.watches[i] ~= NOID then return indexForWatch(i) end
            for index = 1, _G.GetNumQuestLogEntries() do
                local title, _, _, isHeader, _, _, _, id = _G.GetQuestLogTitle(index)
                if title == "No ID" and not isHeader and not id then return index end
            end
        end
    end

    -- Turns sorting on and runs AutoSort, as a quest event would.
    local function AutoSort()
        w.db.enabled = true
        w.onEvent()
    end

    -- Runs change once, right after the game handles the first watch removal, as if
    -- the log changed under the sort.
    local function AfterFirstRemove(change)
        local remove = _G.RemoveQuestWatch
        _G.RemoveQuestWatch = function(index)
            remove(index)
            if change then change() change = nil end
        end
    end

    it("SortOnce leaves room in the cap for a watch on an entry with no quest ID", function()
        w = Setup({ classic = true, log = { Q(1, 10), Q(2, 20), Q(3, 30), { title = "No ID", level = 5 } },
            watches = { NOID }, cap = 3 })
        WatchNoID()
        w.qs.SortOnce()
        assert.same({ NOID, 1, 2 }, w.watches)
    end)

    it("with a no-ID watch filling the cap SortOnce prints and changes nothing", function()
        w = Setup({ classic = true, log = { Q(1, 10), { title = "No ID", level = 5 } }, watches = { NOID }, cap = 1 })
        WatchNoID()
        w.qs.SortOnce()
        assert.same({ NOID }, w.watches)
        assert.equal(0, w.adds + w.removes)
        assert.equal("no room in the tracker: other tracked quests fill it.", w.last())
    end)

    it("AutoSort checks the owned watches past a watch on an entry with no quest ID", function()
        w = Setup({ classic = true, log = { H("Zone"), Q(1, 20), { title = "No ID", level = 5 }, Q(2, 10) },
            watches = { 1, NOID, 2 } })
        WatchNoID()
        AutoSort()
        assert.same({ NOID, 2, 1 }, w.watches)
        assert.is_nil(w.last())
    end)

    describe("a log that moves under a swap", function()
        it("finds a quest whose header collapsed mid-swap, then collapses it back", function()
            -- expanded: Other, Q2, Q3, Zone, Q1; collapsed: Other, Q2, Q3, Zone
            local zone = H("Zone")
            w = Setup({ classic = true, log = { H("Other"), Q(2, 10), Q(3, 15), zone, Q(1, 20) },
                watches = { 3, 2, 1 } })
            AfterFirstRemove(function() zone.collapsed = true end)
            AutoSort()
            -- removing Q1 doesn't find it under the collapsed Zone, so the log expands once
            assert.same({ 2, 3, 1 }, w.watches)
            assert.is_nil(w.last())
            assert.equal(1, w.expands)
            assert.equal(1, w.collapses)
            assert.is_true(zone.collapsed)
        end)

        it("finds a quest added above a header collapsed back by the last window", function()
            -- SortOnce reads the expanded log, then collapses Far back
            local far = H("Far", true)
            local log = { H("Zone"), Q(1, 20), Q(2, 10), far, Q(3, 5, { tag = 81 }) }
            w = Setup({ classic = true, log = log })
            w.qs.SortOnce()
            assert.same({ 2, 1 }, w.watches)
            assert.equal(1, w.expands)
            -- a new quest above Far, tracked: found without expanding again
            table.insert(log, 4, Q(7, 12))
            w.watches[#w.watches + 1] = 7
            w.clearMessages()
            AutoSort()
            assert.same({ 2, 7, 1 }, w.watches)
            assert.is_nil(w.last())
            assert.equal(1, w.expands)
            assert.is_true(far.collapsed)
        end)

        it("finds each quest where it is now when the log moved within a window", function()
            local log = { H("Zone"), Q(1, 20), Q(2, 10), Q(3, 15) }
            w = Setup({ classic = true, log = log, watches = { 1, 2, 3 } })
            AfterFirstRemove(function() table.insert(log, 2, Q(7, 12)) end) -- every quest below shifts down one
            AutoSort()
            assert.same({ 2, 3, 1 }, w.watches)
            assert.is_nil(w.last())
        end)
    end)
end)
