-- Sorts the tracked quests by quest level, lowest at the top by default or highest
-- at the top, by re-adding the quest watches in that order; the stock tracker lists
-- quests in watch order. Where the client scales quests, the level is the scaled one
-- that sets the quest's colour. A manual sort first fills the tracker with
-- every quest in the log except dungeon and raid quests; KeepEasy tracks only the
-- green and grey quests in the log, dungeon and raid quests included.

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
-- The functions that take or return a key are chosen all-or-nothing: the full
-- C_QuestLog set (retail, keys are quest IDs) or the global Classic set (keys are
-- log indexes), never a mix, so a log index can't reach a quest-ID function.
-- Lookups by quest ID (tags, difficulty) take whichever function the client has.
--   count()          entries in the quest log
--   read(i)          { key, questID, level, title } for log entry i, or nil
--   watches()        log indexes of the tracked quests, in watch order
--   add(key), remove(key), watchCount()
--   difficulty(questID)  the scaled level the quest's colour comes from, or nil
--                    where the client doesn't scale
--   tagID(questID)   the quest's tag ID, or nil (untagged, or no tag API)
--   hasTags          whether the client has a tag API at all
--   withFullLog(fn)  runs fn with every quest in reach of count/read (Classic
--                    expands collapsed headers around it); log indexes are only
--                    good inside fn
local API = {}
local MODERN = CQ and CQ.GetNumQuestWatches and CQ.GetQuestIDForQuestWatchIndex
    and CQ.GetLogIndexForQuestID and CQ.GetInfo and CQ.GetNumQuestLogEntries
    and CQ.AddQuestWatch and CQ.RemoveQuestWatch
if MODERN then
    function API.count() return CQ.GetNumQuestLogEntries() end
    function API.read(index)
        local info = CQ.GetInfo(index)
        if info and not info.isHeader and not info.isHidden and not info.isTask and not info.isBounty and info.questID then
            return { key = info.questID, questID = info.questID, level = info.level or 0, title = info.title or "" }
        end
    end
    function API.watches()
        local list = {}
        for i = 1, CQ.GetNumQuestWatches() do
            local id = CQ.GetQuestIDForQuestWatchIndex(i)
            list[#list + 1] = id and CQ.GetLogIndexForQuestID(id) or nil
        end
        return list
    end
    function API.add(key) return CQ.AddQuestWatch(key) end
    function API.remove(key) return CQ.RemoveQuestWatch(key) end
    function API.watchCount() return CQ.GetNumQuestWatches() end
    -- the retail log lists quests under collapsed headers too
    function API.withFullLog(fn) fn() end
else
    local canRead = GetQuestLogTitle and GetNumQuestLogEntries
    function API.count() return canRead and GetNumQuestLogEntries() or 0 end
    function API.read(index)
        local title, level, _, isHeader, _, _, _, questID = GetQuestLogTitle(index)
        if title and not isHeader then
            return { key = index, questID = questID, level = level or 0, title = title }
        end
    end
    function API.watches()
        local list = {}
        if canRead and GetNumQuestWatches and GetQuestIndexForWatch then
            for i = 1, GetNumQuestWatches() do
                list[#list + 1] = GetQuestIndexForWatch(i)
            end
        end
        return list
    end
    function API.add(key) return AddQuestWatch(key) end
    function API.remove(key) return RemoveQuestWatch(key) end
    function API.watchCount() return GetNumQuestWatches and GetNumQuestWatches() or 0 end
    -- The Classic log loop doesn't see quests under collapsed headers, so expand them
    -- all, run fn, then collapse the ones that were collapsed. Log indexes shift on
    -- expand and collapse, so headers are remembered by title, and fn has to read
    -- and change the watches inside the one expanded window.
    function API.withFullLog(fn)
        local expand, collapse = ExpandQuestHeader, CollapseQuestHeader
        if not (canRead and expand and collapse) then return fn() end
        local collapsed = {}
        for i = 1, GetNumQuestLogEntries() do
            local title, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
            if title and isHeader and isCollapsed then collapsed[title] = true end
        end
        if not next(collapsed) then return fn() end
        expand(0)
        local ok, err = pcall(fn)
        -- bottom up, so collapsing a header doesn't shift the ones above it
        for i = GetNumQuestLogEntries(), 1, -1 do
            local title, _, _, isHeader = GetQuestLogTitle(i)
            if isHeader and collapsed[title] then collapse(i) end
        end
        if not ok then error(err, 0) end
    end
end

local getTag = CQ and CQ.GetQuestTagInfo and function(questID)
    local info = CQ.GetQuestTagInfo(questID)
    return info and info.tagID
end or GetQuestTagInfo
API.hasTags = getTag ~= nil
function API.tagID(questID)
    if questID and getTag then return (getTag(questID)) end
end

local getDifficulty = CQ and CQ.GetQuestDifficultyLevel
function API.difficulty(questID)
    if questID and getDifficulty then return getDifficulty(questID) end
end

-- Quests as { key, level, difficulty, title, questID }. key is the quest ID on
-- retail and the log index on Classic; it is what API.add/remove take. difficulty
-- is the level the quest's colour comes from (scaled where the client scales) and
-- is what sorting and the green check use.
local function ReadQuest(index)
    local q = API.read(index)
    if q then q.difficulty = API.difficulty(q.questID) or q.level end
    return q
end

-- The tracked quests, in watch order.
local function ReadWatches()
    local list = {}
    for _, index in ipairs(API.watches()) do
        list[#list + 1] = ReadQuest(index)
    end
    return list
end

-- Every quest in the log, tracked or not. On Classic, call inside API.withFullLog so
-- quests under collapsed headers are seen.
local function ReadLog()
    local list = {}
    for i = 1, API.count() do
        list[#list + 1] = ReadQuest(i)
    end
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
    return tostring(a.key) < tostring(b.key)
end

local function ClearPause()
    passes, paused = 0, false
end

-- Whether two quest lists hold the same quests in the same order.
local function SameOrder(a, b)
    if #a ~= #b then return false end
    for i, q in ipairs(a) do
        if q.key ~= b[i].key then return false end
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
-- the error if a call failed partway.
local function Swap(from, to)
    local _, err = pcall(function()
        for _, q in ipairs(from) do API.remove(q.key) end
        for _, q in ipairs(to) do API.add(q.key) end
    end)
    return err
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
    local ok, now = pcall(ReadWatches)
    if not (ok and SameOrder(now, sorted)) then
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

-- The tracked quests, every quest in the log, and the log quests keep(q) accepts.
-- Prints and returns nil when the quest log can't be read. Call inside API.withFullLog.
local function ReadAll(keep)
    local ok, watches, log, kept = pcall(function()
        local watches = ReadWatches()
        local log, kept = ReadLog(), {}
        for _, q in ipairs(log) do
            if keep(q) then kept[#kept + 1] = q end
        end
        return watches, log, kept
    end)
    if ok then return watches, log, kept end
    Print("couldn't read the quest log: " .. tostring(watches))
end

-- Tracks exactly wanted, arranged, in place of watches. Keeps at most limit, and no
-- more than the tracker has room for; past either the highest levels are dropped.
-- Prints done (%d: how many) after a change. Quests the game won't track are left
-- out rather than undoing the rest.
local function TrackOnly(watches, wanted, done, limit)
    -- watches we never touch (hidden, task or bounty quests) that still take slots
    local others = API.watchCount() - #watches
    local cap = WatchCap()
    if cap then
        cap = math.max(cap - others, 0)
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
    local taken = API.watchCount() - others
    if err then
        Print("couldn't update the tracker: " .. tostring(err))
    elseif taken < #wanted then
        Print(done:format(taken) .. (" The game wouldn't track the other %d."):format(#wanted - taken))
    else
        Print(done:format(taken))
    end
end

-- Tracks every quest in the log except dungeon and raid quests, sorted in the
-- chosen direction, even with sorting off. Also clears a pause.
local function SortOnce()
    if TrackerLocked() then return end
    ClearPause()
    API.withFullLog(function()
        local watches, _, wanted = ReadAll(function(q) return not IsDungeonQuest(q) end)
        if not watches then return end
        if #wanted == 0 then
            Print("no quests to track outside dungeons and raids.")
            return
        end
        local suffix = " Dungeon and raid quests left out."
        if not API.hasTags then
            suffix = ""
            Print("this client doesn't say which quests are dungeon or raid quests, so some may be tracked.")
        end
        TrackOnly(watches, wanted, "tracking %d quest(s), " .. ORDER_TEXT[db.order] .. "." .. suffix)
    end)
end

-- Tracks only the green and grey quests in the log, dungeon and raid quests included.
-- With none, tracks the five lowest-level quests in the log.
local function KeepEasy()
    if TrackerLocked() then return end
    API.withFullLog(function()
        local watches, log, easy = ReadAll(IsEasy)
        if not watches then return end
        if #easy > 0 then
            TrackOnly(watches, easy, "tracking %d green or grey quest(s).")
        elseif #log > 0 then
            TrackOnly(watches, log, "no green or grey quests in your log. Tracking the %d lowest-level quest(s).",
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
            "Left-click to track every quest in your log except dungeon and raid quests, sorted by level (" .. ORDER_TEXT[db.order] .. ").",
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
        Print("/espiutils quests [on | off | status | sort | keepeasy | order [low | high]] (no argument toggles sorting; sort: track every quest except dungeon and raid quests, sorted once even when off; keepeasy: track only green and grey quests; low/high: which level goes at the top)")
    end
end
