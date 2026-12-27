-- The bag sort's move engine: runs one sort at a time, a step per tick, from the plans BagPlan.lua
-- makes. It reads no saved settings: Start gets everything it needs.

local _, EspiUtils = ...

local STEP_INTERVAL = 0.05 -- seconds between move-engine steps
local LOCK_TIMEOUT = 3     -- seconds to wait for item locks to clear
local MAX_PASSES = 60
-- Moves issued per step. Issuing a whole pass at once froze the screen: every move fires lock and
-- bag events, and the bag frame redraws for each. A pass that needs more carries on next step.
local MAX_MOVES_PER_STEP = 12
local MAX_STEPS = 600      -- hard guard on steps in one sort, lock waits not counted
local HITCH_MS = STEP_INTERVAL * 1000 * 2 -- debug: a tick starting this late after the last one is logged

-- both loaded first (see the TOC)
local Plan, Core = EspiUtils.BagPlan, EspiUtils.BagRulesCore
local Scan, SlotKey = Core.Scan, Core.SlotKey

-- Move engine ---------------------------------------------------------------

local run -- state of the sort in progress; nil when idle

-- Formats only when debug is on, so per-move calls cost nothing otherwise.
local function Debug(fmt, ...)
    if run.debug() then run.log(fmt:format(...)) end
end

-- debug timing summary for the result line, "" when debug is off or no tick was timed yet
local function TimingNote()
    if not (run.debug() and run.slowestStep) then return "" end
    return (" (slowest step %.1f ms, longest gap %.0f ms)"):format(run.slowestStep, run.longestGap)
end

local function Stop(reason)
    if not run then return end
    run.ticker:Cancel()
    if reason then
        run.onStop(("sort stopped: %s (pass %d, %d moves)%s"):format(reason, run.passes, run.moves, TimingNote()))
    end
    run = nil
end

local function Done(stuck)
    local message = "already sorted"
    if run.moves + run.merges > 0 then
        message = ("sorted: %d moves, %d merges, %d passes, %.1fs"):format(
            run.moves, run.merges, run.passes, GetTime() - run.start)
    end
    -- Done runs inside the last step, so that step's own time isn't in these. It issues no moves.
    message = message .. TimingNote()
    local locked = stuck > 0 and ("%d locked items not moved"):format(stuck) or nil
    local result = locked and (message .. "; " .. locked) or message
    local onFinish = run.onFinish
    Stop()
    onFinish(result, locked)
end

-- Swap two slots, move into an empty one, or merge (amount splits off just what
-- fits). Anything still in hand after the drop is put back in the from slot.
local function Move(move)
    local a, b, amount = move.from, move.to, move.amount
    if GetCursorInfo() then -- the user grabbed something
        ClearCursor()
        return nil, "something is on your cursor"
    end
    if amount then
        C_Container.SplitContainerItem(a.bag, a.slot, amount)
    else
        C_Container.PickupContainerItem(a.bag, a.slot)
    end
    if not GetCursorInfo() then return nil, "couldn't pick up an item" end
    C_Container.PickupContainerItem(b.bag, b.slot)
    if GetCursorInfo() then
        C_Container.PickupContainerItem(a.bag, a.slot)
        if GetCursorInfo() then
            ClearCursor()
            return nil, "an item got stuck on your cursor"
        end
    end
    run.moved[a], run.moved[b] = move.fromKey, move.toKey
    return true
end

-- only wait on slots we moved: an item locked by trade or mail mustn't stall the sort
local function PendingLocked()
    for s in pairs(run.moved) do
        local info = C_Container.GetContainerItemInfo(s.bag, s.slot)
        if info and info.isLocked then return true end
    end
    return false
end

-- Sends the first MAX_MOVES_PER_STEP moves of plan and returns how many, plus an error if one
-- failed. When more remain, the next step carries this pass on (and plans the rest afresh)
-- instead of starting a new one. onIssue(move) runs right before each move is sent.
local function Issue(plan, onIssue)
    run.carry = #plan > MAX_MOVES_PER_STEP
    for i = 1, math.min(#plan, MAX_MOVES_PER_STEP) do
        local move = plan[i]
        onIssue(move)
        local ok, err = Move(move)
        if not ok then return i - 1, err end
    end
    return math.min(#plan, MAX_MOVES_PER_STEP)
end

local function RememberMerge(move) run.sentMerges[#run.sentMerges + 1] = move end

local function SlotHolds(s, key) return SlotKey(C_Container.GetContainerItemInfo(s.bag, s.slot)) == key end

-- Marks the merges of the last step that the game refused, by slot pair: run.tried[to][from],
-- where to is always the stack topped up. Stacks that swap instead of merging would otherwise be
-- tried forever. A merge that worked isn't marked: a new stack may land in the slot it emptied.
-- Returns the moves that put stacks swapped between regions back.
local function MarkRefusedMerges()
    local tried, undos = run.tried, {}
    for _, move in ipairs(run.sentMerges) do
        local to = move.to
        if not SlotHolds(to, move.toKey) then
            tried[to] = tried[to] or {}
            tried[to][move.from] = true
            local undo = move.undo
            if undo and SlotHolds(undo.from, undo.toKey) and SlotHolds(undo.to, undo.fromKey) then
                undos[#undos + 1] = undo
            end
        end
    end
    run.sentMerges = {}
    return undos
end

local function DebugOrder(move)
    local want, have = move.want, move.have
    Debug("  move %d->%d: %s [sec %d, set %d, ilvl %d] (had %s)", move.fromIndex, move.toIndex,
        want.link, want.section, want.setRank, want.ilvl, have and have.link or "empty")
end

local function DebugUndo(move)
    Debug("pass %d: stacks swapped instead of merging, swapping %s back", run.passes, move.toKey)
end

local function MarkFill(move)
    run.fillTried[move.id] = true
end

local function Step()
    if PendingLocked() then
        local now = GetTime()
        run.lockSince = run.lockSince or now
        if now - run.lockSince > LOCK_TIMEOUT then
            return Stop("timed out waiting for items to unlock")
        end
        return
    end
    run.lockSince = nil
    local moved = run.moved
    run.moved = {}

    run.steps = run.steps + 1
    if run.steps > MAX_STEPS then
        return Stop("gave up after " .. MAX_STEPS .. " steps")
    end
    -- a step that ran out of moves left its pass unfinished: this step carries it on
    if not run.carry then
        if run.passes >= MAX_PASSES then
            return Stop("gave up after " .. MAX_PASSES .. " passes")
        end
        run.passes = run.passes + 1
    end

    local undone, undoErr = Issue(MarkRefusedMerges(), DebugUndo)
    if undoErr then return Stop(undoErr) end
    if undone > 0 then -- let the stacks land; the next step reads every slot that changed
        run.moves = run.moves + undone
        return
    end

    -- Records carry over between passes; only what moved, changed or hadn't loaded is read again.
    local snaps = run.snaps
    for i, region in ipairs(run.regions) do
        local changed
        snaps[i], changed = Scan(region, run.sets, run.rules, snaps[i], moved)
        if changed or run.reshaped then region.des = nil end
    end
    run.reshaped = false
    local plan = {}
    for i, region in ipairs(run.regions) do
        if not region.mergeOnly then Plan.PlanMerges(region, snaps[i], run.tried, plan) end
    end
    if #plan == 0 then Plan.PlanCrossMerges(run.regions, snaps, run.tried, plan) end
    local merged, err = Issue(plan, RememberMerge)
    if err then return Stop(err) end
    if merged > 0 then -- let the merges land, then re-snapshot
        run.reshaped = true -- counts changed: rebuild the desired layouts
        run.merges = run.merges + merged
        Debug("pass %d: %d merges", run.passes, merged)
        return
    end

    Plan.PlanFills(run.regions, snaps, run.fillTried, plan) -- plan is empty: nothing to merge
    local filled
    filled, err = Issue(plan, MarkFill)
    if err then return Stop(err) end
    if filled > 0 then -- let the moves land, then re-snapshot
        run.reshaped = true -- items changed region
        run.moves = run.moves + filled
        Debug("pass %d: %d items to reagent/profession bags", run.passes, filled)
        return
    end

    local stuck = 0
    for i, region in ipairs(run.regions) do
        if not region.mergeOnly then stuck = stuck + Plan.PlanOrder(region, snaps[i], run.layout, plan) end
    end
    local ordered
    ordered, err = Issue(plan, DebugOrder)
    if err then return Stop(err) end
    -- no moves issued: anything still out of place is a locked item
    if ordered == 0 then return Done(stuck) end
    run.moves = run.moves + ordered
    Debug("pass %d: %d moves", run.passes, ordered)
end

-- Debug timing for one tick. ms is the time spent in Step. gap is the time since the previous
-- tick ended, which takes in the frames drawn in between: a gap well past STEP_INTERVAL means
-- the game stalled after our moves (bag events, redraws), not in our own code. Ticks spent
-- waiting on item locks are timed too, since the stall after a step's moves lands in them.
local function Timing(r, started, issued, waited)
    local now = debugprofilestop()
    local ms = now - started
    local gap = r.lastTick and started - r.lastTick or 0
    r.lastTick = now
    r.slowestStep = math.max(r.slowestStep or 0, ms)
    r.longestGap = math.max(r.longestGap or 0, gap)
    if issued > 0 or gap > HITCH_MS then
        local what = waited and ("waiting for locks after step %d"):format(r.steps)
            or ("step %d (pass %d)"):format(r.steps, r.passes)
        r.log(("%s: %d moves, %.1f ms, %.0f ms since last tick"):format(what, issued, ms, gap))
    end
end

local function Tick()
    local r, started = run, run.debug() and debugprofilestop()
    local moves, steps = r.moves + r.merges, r.steps
    local ok, err = pcall(Step)
    if started then Timing(r, started, r.moves + r.merges - moves, r.steps == steps) end
    if not ok then
        ClearCursor() -- the error may have hit between the two pickups
        Stop("Lua error: " .. tostring(err))
        geterrorhandler()(err)
    end
end

-- Starts a sort; the caller checks IsRunning first. sort holds:
--   regions, sets, layout, rules: what to sort and how. A mergeOnly region only trades partial
--     stacks with the others; bank marks the bank's regions
--   debug(): whether to report per-pass detail and timing; asked each time, so it can change mid-sort
--   log(text): gets those debug lines
--   onFinish(result, locked): the sort is done; the result line and the locked-items note (nil when none)
--   onStop(text): the sort was cut short; text says why
local function Start(sort)
    run = {
        regions = sort.regions, sets = sort.sets, layout = sort.layout, rules = sort.rules,
        debug = sort.debug, log = sort.log, onFinish = sort.onFinish, onStop = sort.onStop,
        passes = 0, steps = 0, moves = 0, merges = 0,
        sentMerges = {}, tried = {}, fillTried = {}, moved = {}, snaps = {}, start = GetTime(),
    }
    run.ticker = C_Timer.NewTicker(STEP_INTERVAL, Tick)
end

-- The bank closed, so its slots can't be reached: ends a sort of the bank. A bag sort goes on
-- without the bank's stacks.
local function BankClosed()
    if not run then return end
    local kept, snaps = {}, {}
    for i, region in ipairs(run.regions) do
        if not region.bank then
            kept[#kept + 1] = region
            snaps[#kept] = run.snaps[i]
        elseif not region.mergeOnly then
            return Stop("the bank was closed")
        end
    end
    run.regions, run.snaps = kept, snaps
end

EspiUtils.BagSort = {
    Start = Start,
    Stop = Stop, -- Stop(reason); does nothing when idle
    BankClosed = BankClosed,
    IsRunning = function() return run ~= nil end,
}
