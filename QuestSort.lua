-- Sorts the tracked quests by quest level, lowest at the top by default or highest
-- at the top, by re-adding the quest watches in that order; the stock tracker lists
-- quests in watch order. Where the client scales quests, the level is the scaled one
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

local CQ = C_QuestLog

-- One adapter over the client's quest API; no quest call below goes around it.
-- The log and watch functions are chosen all-or-nothing: the full C_QuestLog set
-- (retail) or the global Classic set, never a mix. Quests are named by quest ID on
-- both; the Classic set looks up a quest's current log index itself when it needs
-- one, so nothing goes stale when headers expand or collapse. No function here
-- takes or returns a log index.
-- The other lookups (tags, difficulty, grey) take whichever function the client has.
--   readLog()        every quest in the log as { questID, level, title },
--                    quests under collapsed headers included; leaves out headers,
--                    hidden, task and bounty quests (retail) and entries with no
--                    quest ID (Classic)
--   watches()        the tracked quests this module owns, as readLog() gives them,
--                    in watch order, and how many watches it left out by the same
--                    rule (otherWatches: they still take tracker slots)
--   add(questID), remove(questID)
--   difficulty(questID)  the scaled level the quest's colour comes from, or nil
--                    where the client doesn't scale
--   isGrey(questID, difficulty)  whether the quest is grey to the player; false
--                    where the client doesn't say
--   hasGrey          whether the client can tell grey quests at all
--   tagID(questID)   the quest's tag ID, or nil (untagged, or no tag API)
--   hasTags          whether the client has a tag API at all
--   withFullLog(fn)  runs fn as one window, returning fn's first value. Classic
--                    expands collapsed headers the first time something inside
--                    needs the full log and collapses them back when fn ends,
--                    error or not; nested calls just run fn. Every function above
--                    opens its own window when called outside one; callers wrap a
--                    batch only to keep it to one expand.
local API = {}
local MODERN = CQ and CQ.GetNumQuestWatches and CQ.GetQuestIDForQuestWatchIndex
    and CQ.GetLogIndexForQuestID and CQ.GetInfo and CQ.GetNumQuestLogEntries
    and CQ.AddQuestWatch and CQ.RemoveQuestWatch
if MODERN then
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
    -- the retail log lists quests under collapsed headers too
    function API.withFullLog(fn) return (fn()) end
else
    -- The Classic log loop doesn't see quests under collapsed headers, and log
    -- indexes shift when headers expand or collapse. So quest IDs are looked
    -- up to a log index at the moment of each call, and the full log is reached by
    -- expanding every header inside a withFullLog window and collapsing back after.
    local canRead = GetQuestLogTitle and GetNumQuestLogEntries
    local canWatch = canRead and GetNumQuestWatches and GetQuestIndexForWatch
    local inWindow = false -- inside a withFullLog window; the outermost one collapses back
    local collapsedOrdinals -- once this window expanded: the collapsed headers by ordinal
                            -- (1st header, 2nd ...), which expanding doesn't change

    -- Expands every header for the rest of the window, once, remembering which were
    -- collapsed.
    local function ExpandAll()
        if collapsedOrdinals or not (canRead and ExpandQuestHeader and CollapseQuestHeader) then return end
        collapsedOrdinals = {}
        local ordinal, any = 0, false
        for i = 1, GetNumQuestLogEntries() do
            local _, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
            if isHeader then
                ordinal = ordinal + 1
                if isCollapsed then collapsedOrdinals[ordinal], any = true, true end
            end
        end
        if any then ExpandQuestHeader(0) end
    end

    -- Collapses the headers ExpandAll found collapsed, bottom up, so collapsing a
    -- header doesn't shift the ones above it.
    local function CollapseBack()
        local collapsed = collapsedOrdinals
        collapsedOrdinals = nil
        if not (collapsed and next(collapsed)) then return end
        local headers = {}
        for i = 1, GetNumQuestLogEntries() do
            if select(4, GetQuestLogTitle(i)) then headers[#headers + 1] = i end
        end
        for ordinal = #headers, 1, -1 do
            if collapsed[ordinal] then CollapseQuestHeader(headers[ordinal]) end
        end
    end

    function API.withFullLog(fn)
        if inWindow then return (fn()) end
        inWindow = true
        local ok, result = pcall(fn)
        inWindow = false
        -- fn's own error wins over one from collapsing back
        local collapsed, collapseErr = pcall(CollapseBack)
        if not ok then error(result, 0) end
        if not collapsed then error(collapseErr, 0) end
        return result
    end

    -- The entry at log index. An entry with no quest ID can't be found again after
    -- a shift, so it is left out; its watch counts as an other.
    local function ReadAt(index)
        local title, level, _, isHeader, _, _, _, questID = GetQuestLogTitle(index)
        if title and not isHeader and questID then
            return { questID = questID, level = level or 0, title = title }
        end
    end

    function API.readLog()
        if not canRead then return {} end
        return API.withFullLog(function()
            ExpandAll()
            local list = {}
            for i = 1, GetNumQuestLogEntries() do list[#list + 1] = ReadAt(i) end
            return list
        end)
    end

    -- The log index of questID among the entries in sight, or nil. Scans the log on
    -- every call, so an index is never stale even if the log moved since the last.
    local function FindQuest(questID)
        for i = 1, GetNumQuestLogEntries() do
            local _, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
            if id == questID and not isHeader then return i end
        end
    end

    -- The log index of questID now, expanding the headers if it isn't in sight, so
    -- a watch is never added or removed under a collapsed header.
    local function IndexOf(questID)
        if not canRead then return end
        local index = FindQuest(questID)
        if not index and not collapsedOrdinals then
            ExpandAll()
            index = FindQuest(questID)
        end
        return index
    end

    -- The owned watches as the log stands, and whether a watch had no log index (its
    -- quest is under a collapsed header).
    local function ScanWatches()
        local list, missing = {}, false
        for i = 1, GetNumQuestWatches() do
            local index = GetQuestIndexForWatch(i)
            if index and index > 0 then
                list[#list + 1] = ReadAt(index)
            else
                missing = true
            end
        end
        return list, missing
    end

    -- The owned watches, expanding the headers if one is out of sight. otherWatches counts
    -- every watch not in the list: no quest ID, or no log index even with the
    -- headers expanded.
    function API.watches()
        local list = canWatch and API.withFullLog(function()
            local list, missing = ScanWatches()
            if missing and not collapsedOrdinals then
                ExpandAll()
                list = ScanWatches()
            end
            return list
        end) or {}
        local total = GetNumQuestWatches and GetNumQuestWatches() or 0
        return list, total - #list
    end
    -- Calls watchFn (AddQuestWatch or RemoveQuestWatch) with questID's current log index.
    local function WatchAt(questID, watchFn)
        API.withFullLog(function()
            local index = IndexOf(questID)
            if index then watchFn(index) end
        end)
    end
    function API.add(questID) WatchAt(questID, AddQuestWatch) end
    function API.remove(questID) WatchAt(questID, RemoveQuestWatch) end
end

local getTag = CQ and CQ.GetQuestTagInfo and function(questID)
    local info = CQ.GetQuestTagInfo(questID)
    return info and info.tagID
end or GetQuestTagInfo
API.hasTags = getTag ~= nil
function API.tagID(questID)
    if getTag then return (getTag(questID)) end
end

local getDifficulty = CQ and CQ.GetQuestDifficultyLevel
function API.difficulty(questID)
    if getDifficulty then return getDifficulty(questID) end
end

-- Retail says how hard each quest is, as its quest log colours do, scaling quests
-- included. Elsewhere a quest is grey when it is further below the player than the
-- client's green range.
local getContentDifficulty = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer
local TRIVIAL = Enum and Enum.RelativeContentDifficulty and Enum.RelativeContentDifficulty.Trivial or 0
local getGreenRange = UnitQuestTrivialLevelRange or GetQuestGreenRange
API.hasGrey = (getContentDifficulty or getGreenRange) ~= nil
function API.isGrey(questID, difficulty)
    if getContentDifficulty then return getContentDifficulty(questID) == TRIVIAL end
    if not getGreenRange or difficulty <= 0 then return false end
    return UnitLevel("player") - difficulty > getGreenRange("player")
end

-- Quests as { questID, level, difficulty, title }. difficulty is the level the quest's colour comes from
-- (scaled where the client scales) and is what sorting and the green check use.
local function AddDifficulty(q)
    q.difficulty = API.difficulty(q.questID) or q.level
end

-- The tracked quests this module owns, in watch order, and how many other watches
-- (ones we never touch) still take tracker slots.
local function ReadWatches()
    local list, otherWatches = API.watches()
    for _, q in ipairs(list) do AddDifficulty(q) end
    return list, otherWatches
end

-- Every quest in the log, tracked or not, quests under collapsed headers included.
local function ReadLog()
    local list = API.readLog()
    for _, q in ipairs(list) do AddDifficulty(q) end
    return list
end

-- Green and grey quests are 3 or more levels below the player (yellow starts at -2).
local function IsEasy(q)
    return q.difficulty > 0 and q.difficulty - UnitLevel("player") <= -3
end

local GROUP_TAGS = {} -- quest tag IDs for dungeon (normal and heroic) and raid quests
do
    local tags = Enum and Enum.QuestTag or {}
    for _, id in ipairs({ tags.Dungeon or 81, tags.Heroic or 85, tags.Raid or 62, tags.Raid10 or 88, tags.Raid25 or 89 }) do
        GROUP_TAGS[id] = true
    end
end

local function IsDungeonQuest(q)
    return GROUP_TAGS[API.tagID(q.questID)] == true
end

-- How many quests the tracker takes, where the client says.
local function WatchCap()
    local consts = Constants and Constants.QuestWatchConsts
    return consts and consts.MAX_QUEST_WATCHES or _G.MAX_WATCHABLE_QUESTS
end

-- Prints and returns true while the tracker can't be changed.
local function TrackerLocked()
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
    return tostring(a.questID) < tostring(b.questID)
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

-- Sorts quests in place in the chosen direction, first trimmed to at most limit;
-- the trim drops the highest levels whichever way they're shown.
local function Arrange(quests, limit)
    if limit and limit < #quests then
        table.sort(quests, function(a, b) return ComesBefore(a, b, "asc") end)
        for i = #quests, limit + 1, -1 do quests[i] = nil end
    end
    table.sort(quests, function(a, b) return ComesBefore(a, b, db.order) end)
end

-- The watches and their sorted copy, or nil when they are already in order.
local function Unsorted()
    local list = ReadWatches()
    if #list < 2 then return end
    local sorted = { unpack(list) }
    Arrange(sorted)
    if not SameOrder(list, sorted) then return list, sorted end
end

-- Untracks the quests in from, then tracks the quests in to, in that order. Returns
-- the error if a call failed partway. One window, so Classic expands at most once.
local function Swap(from, to)
    local _, err = pcall(API.withFullLog, function()
        for _, q in ipairs(from) do API.remove(q.questID) end
        for _, q in ipairs(to) do API.add(q.questID) end
    end)
    return err
end

-- Whether the owned watches are exactly wanted, in order. No difficulty lookups.
local function Verify(wanted)
    return SameOrder((API.watches()), wanted)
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
        Swap(sorted, list)
        paused = true
        Print("the game wouldn't keep the sorted order; sorting paused until you toggle it.")
    end
end

local Schedule

-- Automatic sort, after quest events while sorting is on. Our own re-adds fire
-- QUEST_WATCH_LIST_CHANGED too, but always after Apply returns, and Schedule defers
-- to a timer anyway, so nothing here can re-enter a sort. The follow-up run sees
-- the list already in order and stops; MAX_PASSES stops it if the game keeps
-- undoing the order.
local function AutoSort()
    if not db.enabled then return end
    if InCombatLockdown() then
        EspiUtils.AfterCombat("questSort", Schedule)
        return
    end
    -- one window, so a watch under a collapsed Classic header costs one expand
    API.withFullLog(function()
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
    end)
end

-- The tracked quests, every quest in the log, the log quests keep(q) accepts, and
-- how many other watches take tracker slots. Prints and returns nil when the quest
-- log can't be read.
local function ReadAll(keep)
    local ok, watches, log, kept, otherWatches = pcall(function()
        local watches, otherWatches = ReadWatches()
        local log, kept = ReadLog(), {}
        for _, q in ipairs(log) do
            if keep(q) then kept[#kept + 1] = q end
        end
        return watches, log, kept, otherWatches
    end)
    if ok then return watches, log, kept, otherWatches end
    Print("couldn't read the quest log: " .. tostring(watches))
end

-- Tracks exactly wanted, arranged, in place of watches. Keeps at most limit, and no
-- more than the tracker has room for after the otherWatches we never touch
-- (hidden, task or bounty quests, or Classic entries with no quest ID); past either
-- the highest levels are dropped. Prints done (%d: how many) after a change. Quests
-- the game won't track are left out rather than undoing the rest.
local function TrackOnly(watches, otherWatches, wanted, done, limit)
    local cap = WatchCap()
    if cap then
        cap = math.max(cap - otherWatches, 0)
        if cap == 0 then
            Print("no room in the tracker: other tracked quests fill it.")
            return
        end
        limit = math.min(limit or cap, cap)
    end
    Arrange(wanted, limit)
    if SameOrder(watches, wanted) then
        Print("already tracking those quests.")
        return
    end
    local err = Swap(watches, wanted)
    if err then
        Print("couldn't update the tracker: " .. tostring(err))
        return
    end
    -- The swap went through; a failed read-back only loses the count.
    local ok, taken = pcall(Taken, wanted)
    if not ok then
        Print("updated the tracker, but couldn't read it back: " .. tostring(taken))
    elseif taken < #wanted then
        Print(done:format(taken) .. (" The game wouldn't track the other %d."):format(#wanted - taken))
    else
        Print(done:format(taken))
    end
end

-- Tracks every quest in the log except dungeon and raid quests that aren't grey,
-- sorted in the chosen direction, even with sorting off. Also clears a pause.
-- SortOnce and KeepEasy run in one window so Classic expands its headers at most once.
local function SortOnce()
    if TrackerLocked() then return end
    ClearPause()
    API.withFullLog(function()
        local watches, _, wanted, otherWatches = ReadAll(function(q) return not IsDungeonQuest(q) or API.isGrey(q.questID, q.difficulty) end)
        if not watches then return end
        if #wanted == 0 then
            Print("no quests to track outside dungeons and raids.")
            return
        end
        local suffix = " Dungeon and raid quests left out" .. (API.hasGrey and " unless grey." or ".")
        if not API.hasTags then
            suffix = ""
            Print("this client doesn't say which quests are dungeon or raid quests, so some may be tracked.")
        end
        TrackOnly(watches, otherWatches, wanted, "tracking %d quest(s), " .. ORDER_TEXT[db.order] .. "." .. suffix)
    end)
end

-- Tracks only the green and grey quests in the log, dungeon and raid quests included.
-- With none, tracks the five lowest-level quests in the log.
local function KeepEasy()
    if TrackerLocked() then return end
    API.withFullLog(function()
        local watches, log, easy, otherWatches = ReadAll(IsEasy)
        if not watches then return end
        if #easy > 0 then
            TrackOnly(watches, otherWatches, easy, "tracking %d green or grey quest(s).")
        elseif #log > 0 then
            TrackOnly(watches, otherWatches, log, "no green or grey quests in your log. Tracking the %d lowest-level quest(s).",
                FALLBACK_KEEP)
        else
            Print("no quests in your log.")
        end
    end)
end

local RequestAutoSort = EspiUtils.Debounce(AutoSort)
function Schedule()
    if not db.enabled then return end
    RequestAutoSort()
end

-- Only automatic sorting listens; the Sort button and slash commands don't need events.
local EVENTS = { "QUEST_ACCEPTED", "QUEST_WATCH_LIST_CHANGED", "PLAYER_ENTERING_WORLD" }
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Schedule)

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
    return _G.ObjectiveTrackerFrame or _G.WatchFrame or _G.QuestWatchFrame
end

local function AttachTrackerButton(tracker)
    local parent = tracker.Header or _G.WatchFrameHeader or tracker
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(44, 20)
    button:SetFrameLevel(parent:GetFrameLevel() + 5)
    button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -32, -2)
    button:SetText("Sort")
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

function EspiUtils.InitializeQuestSort(settings)
    db = EspiUtils.SubTable(settings, "questSort")
    EspiUtils.ApplyDefaults(db, DEFAULTS, { valid = { order = function(v) return ORDER_TEXT[v] ~= nil end } })
    -- Retail's tracker is its own addon; classic's is part of FrameXML.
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
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, DEFAULTS, { overwrite = true })
        Resume()
    end,
}

local ORDER_WORDS = { low = "asc", high = "desc" }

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
        Print("/espiutils quests [on | off | status | sort | keepeasy | order [low | high]] (no argument toggles sorting; sort: track every quest except dungeon and raid quests that aren't grey, sorted once even when off; keepeasy: track only green and grey quests; low/high: which level goes at the top)")
    end
end
