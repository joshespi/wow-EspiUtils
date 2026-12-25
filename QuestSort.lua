-- Sorts the tracked quests by quest level, lowest at the top by default or highest
-- at the top, by re-adding the quest watches that are out of place; the stock tracker
-- lists quests in watch order. Where the client scales quests, the level is the scaled one
-- that sets the quest's colour. A manual sort first fills the tracker with
-- every quest in the log except dungeon and raid quests that aren't grey; KeepEasy
-- tracks only the green and grey quests in the log, dungeon and raid quests included.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Quest sort", "33ccff")

local DEFAULTS = { enabled = false, order = "asc" }
local ORDER_TEXT = { asc = "lowest level at the top", desc = "highest level at the top" }
local db                -- EspiUtilsDB.questSort
local passes = 0        -- consecutive sorts that changed the order
local MAX_PASSES = 3    -- past this, sorting pauses until toggled or the order settles
local paused = false    -- the game wouldn't keep the order
local FALLBACK_KEEP = 5 -- KeepEasy with nothing green or grey keeps this many lowest-level quests
local GUARD_TIME = 1    -- seconds a reorder's late events can still clear the player's waypoint
local LEVEL_DELAY = 1   -- seconds from levelling to the sort, so the quest levels have updated

local CQ = C_QuestLog
local ST = C_SuperTrack or {}
local getContentDifficulty = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer

-- Whether the client has every quest function the adapter below calls. Without them the
-- module does nothing; the manual actions and turning sorting on say so.
local SUPPORTED = CQ and CQ.GetNumQuestWatches and CQ.GetQuestIDForQuestWatchIndex
    and CQ.GetLogIndexForQuestID and CQ.GetInfo and CQ.GetNumQuestLogEntries
    and CQ.AddQuestWatch and CQ.RemoveQuestWatch and CQ.GetQuestTagInfo
    and CQ.GetQuestDifficultyLevel and getContentDifficulty and true or false
local UNSUPPORTED = "this game client isn't supported."

-- One adapter over the client's quest API; no quest call below goes around it.
-- Quests are named by quest ID; no function here takes or returns a log index.
--   readLog()        every quest in the log as { questID, level, title },
--                    quests under collapsed headers included; leaves out headers,
--                    hidden, task and bounty quests
--   watches()        the tracked quests this module owns, as readLog() gives them,
--                    in watch order, and how many watches it left out by the same
--                    rule (otherWatches: they still take tracker slots)
--   add(questID), remove(questID)
--   difficulty(questID)  the scaled level the quest's colour comes from, or nil
--                    where the game gives none
--   rating(questID)  how hard the game says the quest is for the player, an
--                    Enum.RelativeContentDifficulty value, or nil
--   tagID(questID)   the quest's tag ID, or nil when untagged
--   waypoint()       the quest the waypoint arrow follows, or nil
--   otherWaypoint(questID)  whether the player follows anything but questID: another
--                    quest, their own map pin, tracked content, a map icon or a vignette
--   setWaypoint(questID)
local API = {}

-- The entry at log index, or nil when left out.
local function ReadAt(index)
    local info = CQ.GetInfo(index)
    if info and not info.isHeader and not info.isHidden and not info.isTask and not info.isBounty and info.questID then
        return { questID = info.questID, level = info.level or 0, title = info.title or "" }
    end
end
function API.readLog()
    local list = {}
    for i = 1, CQ.GetNumQuestLogEntries() do list[#list + 1] = ReadAt(i) end
    return list
end
function API.watches()
    local list, total = {}, CQ.GetNumQuestWatches()
    for i = 1, total do
        local id = CQ.GetQuestIDForQuestWatchIndex(i)
        local index = id and CQ.GetLogIndexForQuestID(id)
        list[#list + 1] = index and ReadAt(index) or nil
    end
    return list, total - #list
end
function API.add(questID) return CQ.AddQuestWatch(questID) end
function API.remove(questID) return CQ.RemoveQuestWatch(questID) end
function API.difficulty(questID) return CQ.GetQuestDifficultyLevel(questID) end
function API.rating(questID) return getContentDifficulty(questID) end
function API.tagID(questID)
    local info = CQ.GetQuestTagInfo(questID)
    return info and info.tagID
end

-- What C_SuperTrack's name returns, or nil where the client lacks it.
local function SuperTrack(name, ...)
    if ST[name] then return ST[name](...) end
end
function API.waypoint()
    local id = SuperTrack("GetSuperTrackedQuestID")
    return id ~= 0 and id or nil
end
function API.otherWaypoint(questID)
    local id = API.waypoint()
    return id ~= nil and id ~= questID
        or SuperTrack("IsSuperTrackingUserWaypoint") or SuperTrack("IsSuperTrackingContent")
        or SuperTrack("IsSuperTrackingMapPin") or SuperTrack("GetSuperTrackedVignette") ~= nil
end
function API.setWaypoint(questID) SuperTrack("SetSuperTrackedQuestID", questID) end

-- Sets q.difficulty, the level sorting uses: the scaled level the quest's colour comes
-- from, else its plain level.
local function AddDifficulty(q)
    q.difficulty = API.difficulty(q.questID) or q.level
end

-- The tracked quests this module owns, in watch order, with their difficulty.
local function ReadWatches()
    local list = API.watches()
    for _, q in ipairs(list) do AddDifficulty(q) end
    return list
end

-- Every quest in the log, tracked or not, quests under collapsed headers included, with
-- their difficulty, the game's rating, which the green and grey checks use, and tag ID.
local function ReadLog()
    local list = API.readLog()
    for _, q in ipairs(list) do
        AddDifficulty(q)
        q.rating = API.rating(q.questID)
        q.tagID = API.tagID(q.questID)
    end
    return list
end

-- The game's ratings for grey and green quests. A quest with no rating is neither.
local RATINGS = Enum and Enum.RelativeContentDifficulty or {}
local GREY, GREEN = RATINGS.Trivial or 0, RATINGS.Easy or 1

local function IsGrey(q) return q.rating == GREY end
local function IsEasy(q) return q.rating == GREY or q.rating == GREEN end

local GROUP_TAGS = {} -- quest tag IDs for dungeon (normal and heroic) and raid quests
do
    local tags = Enum and Enum.QuestTag or {}
    for _, id in ipairs({ tags.Dungeon or 81, tags.Heroic or 85, tags.Raid or 62, tags.Raid10 or 88, tags.Raid25 or 89 }) do
        GROUP_TAGS[id] = true
    end
end

local function IsDungeonQuest(q)
    return q.tagID ~= nil and GROUP_TAGS[q.tagID] == true
end

-- How many quests the tracker takes, where the client says.
local function WatchCap()
    local consts = Constants and Constants.QuestWatchConsts
    return consts and consts.MAX_QUEST_WATCHES
end

-- Prints and returns true while the tracker can't be changed.
local function TrackerLocked()
    if not SUPPORTED then
        Print(UNSUPPORTED)
        return true
    end
    if not InCombatLockdown() then return false end
    Print("can't change the tracker in combat.")
    return true
end

-- Only the level flips with the requested order; ties stay in title order.
local function ComesBefore(a, b, order)
    if a.difficulty ~= b.difficulty then
        if order == "desc" then return a.difficulty > b.difficulty end
        return a.difficulty < b.difficulty
    end
    if a.title ~= b.title then return a.title < b.title end
    return a.questID < b.questID
end

local function ClearPause()
    passes, paused = 0, false
end

-- Whether two quest lists hold the same quests in the same order.
local function SameOrder(a, b)
    if #a ~= #b then return false end
    for i, q in ipairs(a) do
        if q.questID ~= b[i].questID then return false end
    end
    return true
end

-- Sorts quests in place in the given order, first trimmed to at most limit; the trim
-- drops the highest levels whichever way they're shown.
local function Arrange(quests, order, limit)
    if limit and limit < #quests then
        table.sort(quests, function(a, b) return ComesBefore(a, b, "asc") end)
        for i = #quests, limit + 1, -1 do quests[i] = nil end
    end
    table.sort(quests, function(a, b) return ComesBefore(a, b, order) end)
end

-- The watches and their sorted copy, or nil when they are already in order.
local function Unsorted()
    local list = ReadWatches()
    if #list < 2 then return end
    local sorted = { unpack(list) }
    Arrange(sorted, db.order)
    if not SameOrder(list, sorted) then return list, sorted end
end

-- How many of wanted the owned watches include.
local function Taken(wanted)
    local tracked = {}
    for _, q in ipairs((API.watches())) do tracked[q.questID] = true end
    local taken = 0
    for _, q in ipairs(wanted) do
        if tracked[q.questID] then taken = taken + 1 end
    end
    return taken
end

-- Keeping the waypoint. When a quest is untracked, Blizzard_QuestSuperTracking.lua clears
-- the waypoint arrow if it follows that quest, on QUEST_WATCH_LIST_CHANGED, and re-adding
-- the quest doesn't bring it back. That event may come during the reorder or after it, so
-- a guard on the quest puts the waypoint back on the next frame, and again on the frame
-- after any untrack event for it in the next GUARD_TIME seconds. The guard ends early if
-- the player follows something else.
local guard -- { questID, held (waiting for combat to end) }, or nil
local guardEvents = CreateFrame("Frame")

local function EndGuard()
    guard = nil
    guardEvents:UnregisterAllEvents()
end

local function RestoreWaypoint()
    if not guard then return end
    if InCombatLockdown() then
        guard.held = true
        EspiUtils.AfterCombat("questSortWaypoint", RestoreWaypoint)
        return
    end
    local questID = guard.questID
    -- A quest that is no longer tracked was left out, or untracked by the player.
    if API.otherWaypoint(questID) or Taken({ guard }) == 0 then
        EndGuard()
        return
    end
    if not API.waypoint() then API.setWaypoint(questID) end
    if guard and guard.held then EndGuard() end
end

guardEvents:SetScript("OnEvent", function(_, event, questID, tracked)
    if not guard then return end
    if event == "SUPER_TRACKING_CHANGED" then
        if API.otherWaypoint(guard.questID) then EndGuard() end
    elseif questID == guard.questID and tracked == false then
        C_Timer.After(0, RestoreWaypoint) -- by then Blizzard's own handler has run
    end
end)

local function GuardWaypoint(questID)
    local mine = { questID = questID }
    guard = mine
    guardEvents:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
    guardEvents:RegisterEvent("SUPER_TRACKING_CHANGED")
    C_Timer.After(0, RestoreWaypoint)
    C_Timer.After(GUARD_TIME, function()
        if guard == mine and not mine.held then EndGuard() end
    end)
end

-- Turns the watches in from into to, moving as few as it can: new watches go to the end
-- of the list, so the quests that already start to in the right order stay, the rest of
-- from is untracked, and the rest of to is tracked in order. all: move every quest, for
-- undoing a swap that may have stopped anywhere. Returns the error if a call failed partway.
local function Swap(from, to, all)
    local read, followed = pcall(API.waypoint) -- failing to read it mustn't stop the sort
    local _, err = pcall(function()
        local kept = 0 -- how many of to stay, from its start
        for _, q in ipairs(from) do
            local nextKept = not all and to[kept + 1]
            if nextKept and nextKept.questID == q.questID then
                kept = kept + 1
            else
                if read and followed == q.questID then GuardWaypoint(q.questID) end
                API.remove(q.questID)
            end
        end
        for i = kept + 1, #to do API.add(to[i].questID) end
    end)
    return err
end

-- Whether the owned watches are exactly wanted, in order. No difficulty lookups.
local function Verify(wanted)
    return SameOrder((API.watches()), wanted)
end

-- Reorders the watches in list as sorted. If the watches don't come out in that
-- order (the game dropped some, e.g. a watch cap, or kept them in another order),
-- puts the original watches back and pauses automatic sorting. Only AutoSort calls
-- this, so sorting is on whenever it runs.
local function Apply(list, sorted)
    local err = Swap(list, sorted)
    if err then
        Print("couldn't reorder the tracker: " .. tostring(err))
    end
    local ok, same = pcall(Verify, sorted)
    if not (ok and same) then
        Swap(sorted, list, true)
        paused = true
        Print("the game wouldn't keep the sorted order; sorting paused until you toggle it.")
    end
end

local Schedule

-- Automatic sort, after quest events while sorting is on. Our own changes fire
-- QUEST_WATCH_LIST_CHANGED too, possibly before Apply returns, but Schedule defers
-- to a timer, so nothing here can re-enter a sort. The follow-up run sees
-- the list already in order and stops; MAX_PASSES stops it if the game keeps
-- undoing the order.
local function AutoSort()
    if not db.enabled then return end
    if InCombatLockdown() then
        EspiUtils.AfterCombat("questSort", Schedule)
        return
    end
    local list, sorted = Unsorted()
    if not list then
        ClearPause()
        return
    end
    if paused then return end
    -- Each pass's own watch events bring us back here; if the order never
    -- settles (the game refuses to keep it), stop instead of looping.
    passes = passes + 1
    if passes > MAX_PASSES then
        paused = true
        Print("the game keeps changing the tracker order back; sorting paused until you toggle it.")
        return
    end
    Apply(list, sorted)
end

-- Decides what a manual action tracks. Reads and changes nothing in the game.
--   state     { log (every quest in the log, from ReadLog), watches (the owned ones, in
--             watch order), otherWatches (how many watches we never touch: hidden, task or
--             bounty quests, or ones not in the log), cap (the tracker's, or nil), order }
--   keep(q)   whether the action wants the log quest
--   fallback  when it wants none: track this many of the log's lowest levels; nil: none
-- Returns why, wanted (the quests to track, in order) and how many the cap left out,
-- highest levels first. why is "kept" or "fallback" for a change, "same" when they are
-- already tracked in that order, or, with nothing else returned, "none" (no quests to
-- track) or "full" (the other watches fill the tracker).
local function Choose(state, keep, fallback)
    local why, wanted = "kept", {}
    for _, q in ipairs(state.log) do
        if keep(q) then wanted[#wanted + 1] = q end
    end
    local count = #wanted
    if count == 0 and fallback then
        why, wanted = "fallback", { unpack(state.log) }
        count = math.min(#wanted, fallback)
    end
    if count == 0 then return "none" end
    local room = state.cap and math.max(state.cap - state.otherWatches, 0) or count
    if room == 0 then return "full" end
    Arrange(wanted, state.order, math.min(count, room))
    if SameOrder(state.watches, wanted) then why = "same" end
    return why, wanted, count - #wanted
end

-- What Choose needs to know. Errors when the quest log can't be read.
local function ReadState()
    local watches, otherWatches = API.watches()
    return { log = ReadLog(), watches = watches, otherWatches = otherWatches, cap = WatchCap(), order = db.order }
end

-- Tracks exactly wanted in place of watches. Quests the game won't track are left out
-- rather than undoing the rest; a call that errors partway puts the original watches
-- back and returns the error.
local function TrackOnly(watches, wanted)
    local err = Swap(watches, wanted)
    if err then Swap(wanted, watches, true) end
    return err
end

-- Runs a manual action, even with sorting off, and prints the outcome. Also clears a
-- pause. keep and fallback are as for Choose; messages has a text for its "none", "kept"
-- and "fallback" (%d in the last two: how many quests are tracked).
local function RunAction(messages, keep, fallback)
    if TrackerLocked() then return end
    ClearPause()
    local read, state = pcall(ReadState)
    if not read then
        Print("couldn't read the quest log: " .. tostring(state))
        return
    end
    local why, wanted, leftOut = Choose(state, keep, fallback)
    if why == "none" then
        Print(messages.none)
        return
    elseif why == "full" then
        Print("no room in the tracker: other tracked quests fill it.")
        return
    end
    local capped = leftOut > 0 and (" Highest levels left out: %d."):format(leftOut) or ""
    if why == "same" then
        Print("already tracking those quests." .. capped)
        return
    end
    local err = TrackOnly(state.watches, wanted)
    if err then
        Print("couldn't update the tracker: " .. tostring(err))
        return
    end
    -- The swap went through; a failed read-back only loses the count.
    local ok, taken = pcall(Taken, wanted)
    if not ok then
        Print("updated the tracker, but couldn't read it back: " .. tostring(taken))
        return
    end
    local refused = #wanted - taken
    Print(messages[why]:format(taken)
        .. (refused > 0 and (" The game wouldn't track the other %d."):format(refused) or "") .. capped)
end

-- Tracks every quest in the log except dungeon and raid quests that aren't grey,
-- sorted in the chosen direction.
local function SortOnce()
    RunAction({
        none = "no quests to track outside dungeons and raids.",
        kept = "tracking %d quest(s), " .. ORDER_TEXT[db.order] .. ". Dungeon and raid quests left out unless grey.",
    }, function(q) return not IsDungeonQuest(q) or IsGrey(q) end)
end

-- Tracks only the green and grey quests in the log, dungeon and raid quests included.
-- With none, tracks the five lowest-level quests in the log.
local function KeepEasy()
    RunAction({
        none = "no quests in your log.",
        kept = "tracking %d green or grey quest(s).",
        fallback = "no green or grey quests in your log. Tracking the %d lowest-level quest(s).",
    }, IsEasy, FALLBACK_KEEP)
end

local RequestAutoSort = EspiUtils.Debounce(AutoSort)
function Schedule()
    if not (SUPPORTED and db.enabled) then return end
    RequestAutoSort()
end

local RequestLevelSort = EspiUtils.Debounce(Schedule, LEVEL_DELAY)

-- Only automatic sorting listens; the Sort button and slash commands don't need events.
local EVENTS = { "QUEST_ACCEPTED", "QUEST_WATCH_LIST_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP" }
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    -- Scaled quest levels follow the player's.
    if event == "PLAYER_LEVEL_UP" then RequestLevelSort() else Schedule() end
end)

-- Applies the settings: listens for quest events only while sorting is on, and
-- clears the pause so the next sort tries again.
local function Resume()
    for _, event in ipairs(EVENTS) do
        -- pcall: not every client has every event
        pcall(db.enabled and events.RegisterEvent or events.UnregisterEvent, events, event)
    end
    ClearPause()
    Schedule()
end

local function SetEnabled(on)
    db.enabled = on and true or false
    Resume()
    if db.enabled and not SUPPORTED then
        Print(UNSUPPORTED)
        return
    end
    Print(db.enabled and "on: tracked quests sort by level." or "off: the tracker keeps its current order.")
end

-- order: "asc" (lowest level at the top) or "desc" (highest level at the top).
local function SetOrder(order)
    if not ORDER_TEXT[order] then return end
    db.order = order
    Resume()
    Print(ORDER_TEXT[order] .. "." .. (db.enabled and "" or " Sorting is off; turn it on to apply."))
end

local function Status()
    Print(("%s, %s.%s"):format(EspiUtils.OnOff(db.enabled), ORDER_TEXT[db.order],
        paused and " Paused: the game wouldn't keep the order; toggle sorting to try again." or ""))
end

-- A Sort button on the tracker header: left-click sorts once, right-click runs KeepEasy.
-- Added through EspiUtils.WhenFrame: the tracker may load after us, and frames are not
-- touched in combat.
local function GetTracker()
    return _G.ObjectiveTrackerFrame
end

local function AttachTrackerButton(tracker)
    local parent = tracker.Header or tracker
    local button = EspiUtils.NewButton(parent, 44, 20, "Sort")
    button:SetFrameLevel(parent:GetFrameLevel() + 5)
    button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -32, -2)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then KeepEasy() else SortOnce() end
    end)
    EspiUtils.SetTooltip(button, function()
        return "Quest tracker",
            "Left-click to track every quest in your log except dungeon and raid quests that aren't grey, sorted by level (" .. ORDER_TEXT[db.order] .. ").",
            "Right-click to track only green and grey quests, dungeon quests included, or the five lowest-level quests if none qualify."
    end, "ANCHOR_LEFT")
end

-- store: EspiUtilsDB.questSort.
function EspiUtils.InitializeQuestSort(store)
    db = store
    EspiUtils.ApplyDefaults(db, DEFAULTS, { valid = { order = function(v) return ORDER_TEXT[v] ~= nil end } })
    if not SUPPORTED then return end
    -- The tracker is its own addon, which may load after us.
    EspiUtils.WhenFrame(GetTracker, "Blizzard_ObjectiveTracker", AttachTrackerButton, {
        combat = true,
        missing = function() Print("quest tracker not found, no Sort button. Use /espiutils quests sort.") end,
    })
    Resume()
end

EspiUtils.QuestSort = {
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    SetOrder = SetOrder,
    KeepEasy = KeepEasy,
    SortOnce = SortOnce,
    Choose = Choose, -- for the specs
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, DEFAULTS, { overwrite = true })
        Resume()
    end,
}

local ORDER_WORDS = { low = "asc", high = "desc" }

local USAGE = "[on | off | status | sort | keepeasy | order [low | high]]"
EspiUtils.QuestSort.Usage = USAGE

-- action is already lowercased by the /espiutils dispatcher.
function EspiUtils.HandleQuestSortCommand(action, value)
    value = value:lower()
    if EspiUtils.HandleToggleCommand(action, function() return db.enabled end, SetEnabled, Status) then
        return
    elseif action == "order" and value == "" then
        SetOrder(db.order == "desc" and "asc" or "desc")
    elseif action == "order" and ORDER_WORDS[value] then
        SetOrder(ORDER_WORDS[value])
    elseif action == "sort" then
        SortOnce()
    elseif action == "keepeasy" then
        KeepEasy()
    else
        Print("/espiutils quests " .. USAGE .. " (no argument toggles sorting; sort: track every quest except dungeon and raid quests that aren't grey, sorted once even when off; keepeasy: track only green and grey quests; low/high: which level goes at the top)")
    end
end
