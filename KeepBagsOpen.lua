-- Reopens Blizzard bags after anything other than you closes them.
-- Post-hooks only. Replacing CloseAllBags/CloseAllWindows taints Escape and
-- blocks HideUIPanel in combat.

local ADDON, EspiUtils = ...

local DEFAULTS = { enabled = true, reagent = true }
local db                   -- EspiUtilsDB.keep, set by InitKeepBagsOpen
local pendingUser = false   -- a bag toggle ran; record result next frame
local batch                 -- bag hides seen since last Process
local reconciling = false
local bagFrames = {}
local deferred              -- wanted bags left closed because of combat
local lastOpened = "none"       -- bag IDs Reconcile last reopened, for block reports
local lastOpenedAt
local reported = {}             -- blocked functions already printed this session
local MAX_BLOCKED = 10

local PANEL_KEYS = { "left", "center", "right", "doublewide", "fullscreen" }

local function KeyringID()
    if KEYRING_CONTAINER and C_ActionBar and C_ActionBar.ShouldShowKeyring and C_ActionBar.ShouldShowKeyring() then
        return KEYRING_CONTAINER
    end
end

local MAX_BAG = EspiUtils.LAST_BAG

local REAGENT_ID = Enum.BagIndex and Enum.BagIndex.ReagentBag -- nil on clients without a reagent bag

-- Same order as OpenAllBags so frames land where Blizzard puts them. Rebuilt per call:
-- it is a handful of IDs, cheap next to the IsBagOpen calls made for each.
local function TrackedIDs()
    local ids = {}
    for id = BACKPACK_CONTAINER, MAX_BAG do
        if id ~= REAGENT_ID or db.reagent then
            ids[#ids + 1] = id
        end
    end
    ids[#ids + 1] = KeyringID() -- nil (no-op) on clients without a keyring
    return ids
end

local function Snapshot()
    local open = {}
    for _, id in ipairs(TrackedIDs()) do
        if IsBagOpen(id) then
            open[#open + 1] = id
        end
    end
    return open
end

local function Allowed()
    return not ContainerFrame_AllowedToOpenBags or ContainerFrame_AllowedToOpenBags()
end

local function HasSlots(id)
    return EspiUtils.NumSlots(id) > 0
end

-- Walks TrackedIDs so the tracked-bag rule and open order live in one place.
-- Returns nil when nothing is missing, the usual case on every bag update.
local function Missing()
    if #db.want == 0 then return end
    local list
    for _, id in ipairs(TrackedIDs()) do
        if tContains(db.want, id) and HasSlots(id) and not IsBagOpen(id) then
            list = list or {}
            list[#list + 1] = id
        end
    end
    return list
end

local Reconcile

-- Fallback only, for panels that close without HideUIPanel. The hooks in
-- HookAll (OnUnblockSignal) are what normally reopen bags once allowed, so
-- the poll stops after MAX_RETRIES instead of running as long as a panel is up.
local MAX_RETRIES = 10
local retryCount = 0
local RequestRetry = EspiUtils.Debounce(function()
    retryCount = retryCount + 1
    Reconcile()
end, 0.5)

-- Wanted bags are closed because the game isn't allowing bags right now.
local waitingForAllowed = false
local RequestReconcile = EspiUtils.Debounce(function() Reconcile() end)

-- Something that can unblock bags just happened (a panel hid, windows closed,
-- the UI came back). Next frame, so the panel layout has settled and an
-- Escape batch in progress finishes first. A flag check when nothing waits.
local function OnUnblockSignal()
    if waitingForAllowed and db.enabled then RequestReconcile() end
end

local function OpenList(list)
    for _, id in ipairs(list) do
        OpenBag(id)
    end
end

function Reconcile()
    -- A toggle you just made hasn't been recorded yet; Process will run us.
    if not db.enabled or pendingUser then return end
    -- Bags opened from addon code are tainted, and using an item from a
    -- tainted bag in combat gets blocked. PLAYER_REGEN_ENABLED runs us again.
    if InCombatLockdown() then
        deferred = Missing()
        return
    end
    deferred = nil
    local list = Missing()
    -- Center panels, hidden UI, cinematics: wait until bags are allowed again.
    if list and not Allowed() then
        waitingForAllowed = true
        if retryCount < MAX_RETRIES then RequestRetry() end
        return
    end
    waitingForAllowed = false
    retryCount = 0
    if not list then return end
    lastOpened, lastOpenedAt = table.concat(list, ","), GetTime()
    reconciling = true
    EspiUtils.SafeCall(OpenList, list)
    reconciling = false
end

-- Toggles are no-ops while blocked; don't let those wipe the saved state.
-- Bags waiting for combat to end are closed but still wanted; a toggle made
-- meanwhile must not drop them.
local function SaveState()
    if not Allowed() then return end
    local open = Snapshot()
    if deferred then
        for _, id in ipairs(deferred) do
            if not tContains(open, id) then
                open[#open + 1] = id
            end
        end
    end
    db.want = open
end

local function Process()
    if pendingUser then
        pendingUser = false
        SaveState()
    end
    batch = nil
    Reconcile()
end

local Schedule = EspiUtils.Debounce(Process)

-- Deferred: OpenBackpack calls ToggleBackpack internally, so the outermost
-- hook (last to run) decides whether this was you or the game.
local function MarkUser()
    pendingUser = true
    Schedule()
end

local function ClearUser()
    pendingUser = false
end

-- Forbidden frames error when touched from addon code; skip them.
local function ShownOther(f)
    return type(f) == "table" and not bagFrames[f]
        and not (f.IsForbidden and f:IsForbidden())
        and f.IsShown and f:IsShown()
end

-- Windows Escape could close alongside the bags.
local function CollectOthers()
    local shown = {}
    if GetUIPanel then
        for _, key in ipairs(PANEL_KEYS) do
            local f = GetUIPanel(key)
            if ShownOther(f) then shown[#shown + 1] = f end
        end
    end
    if UISpecialFrames then
        for _, name in pairs(UISpecialFrames) do
            local f = _G[name]
            if ShownOther(f) then shown[#shown + 1] = f end
        end
    end
    return shown
end

-- First hide in a batch runs inside CloseAllBags, before CloseWindows,
-- so other windows are still up here.
local function OnBagHide()
    if reconciling then return end
    if not batch then
        batch = { others = CollectOthers() }
    end
    Schedule()
end

-- Escape: if it also closed another window, put bags back now (no flicker).
-- If bags were the only thing it closed, that's you closing them. Reopening
-- in that case would eat every Escape press.
local function OnGameMenuToggle()
    if not batch or batch.esc then return end
    batch.esc = true
    for _, f in ipairs(batch.others) do
        if not f:IsShown() then
            Reconcile()
            return
        end
    end
    SaveState()
end

-- Hooks can't be removed, so the enabled check lives here once instead of in
-- every handler.
local function WhenEnabled(fn)
    return function(...)
        if db.enabled then fn(...) end
    end
end

local function HookAll()
    local onHide, onUser = WhenEnabled(OnBagHide), WhenEnabled(MarkUser)
    local function Hook(f)
        if not f or bagFrames[f] then return end
        bagFrames[f] = true
        f:HookScript("OnHide", onHide)
        local close = f.CloseButton or _G[(f:GetName() or "") .. "CloseButton"]
        if close then
            close:HookScript("OnClick", onUser)
        end
    end
    if ContainerFrameContainer and ContainerFrameContainer.ContainerFrames then
        for _, f in ipairs(ContainerFrameContainer.ContainerFrames) do
            Hook(f)
        end
    end
    Hook(ContainerFrameCombinedBags)
    -- Clients without ContainerFrameContainer only have the numbered globals.
    for i = 1, NUM_CONTAINER_FRAMES or 13 do
        Hook(_G["ContainerFrame" .. i])
    end

    for _, name in ipairs({ "ToggleAllBags", "ToggleBackpack", "ToggleBag" }) do
        if _G[name] then hooksecurefunc(name, onUser) end
    end
    for _, name in ipairs({ "OpenBackpack", "OpenAllBags" }) do
        if _G[name] then hooksecurefunc(name, ClearUser) end
    end
    if ToggleGameMenu then
        hooksecurefunc("ToggleGameMenu", WhenEnabled(OnGameMenuToggle))
    end

    -- "Bags allowed again" has no event; these are the usual ways it happens.
    -- OnUnblockSignal checks its own flags, so no WhenEnabled wrapper.
    for _, name in ipairs({ "HideUIPanel", "CloseWindows" }) do
        if _G[name] then hooksecurefunc(name, OnUnblockSignal) end
    end
    if UIParent then
        UIParent:HookScript("OnShow", OnUnblockSignal)
    end
end

local Print = EspiUtils.Printer("Keep bags open", "33ff99")

local function Ago(seconds)
    -- Entries saved before this stored a number hold "1.2s" or "never".
    if type(seconds) == "string" then return seconds end
    return seconds and ("%.1fs ago"):format(seconds) or "never"
end

-- Bags reopened from addon code are tainted, so frames opened from them (the
-- stack-split box and others) are too, and the keys they pass on to
-- RunBinding get blocked. That is harmless, but the game's "disable this
-- addon?" popup isn't. The addon never calls RunBinding itself, so after a
-- reopen any RunBinding block is this case, even if the frame that passed the
-- key has already closed. Any other block keeps its popup.
-- Both the event and the popup it shows have this name.
local FORBIDDEN = "ADDON_ACTION_FORBIDDEN"
local hidePopup = false -- cleared if another addon's popup replaces ours

local function IsKnownReopenBlock(event, func)
    return event == FORBIDDEN and func == "RunBinding()" and db.enabled and lastOpenedAt ~= nil
end

-- Hiding a Blizzard popup from addon code runs its OnHide tainted, which can
-- taint the shared popup state and get a later secure popup blocked; pcall
-- does not prevent that. pcall only means a changed popup API leaves the popup
-- up instead of raising an error. Does nothing if the popup isn't showing.
local function HidePopup()
    if not hidePopup then return end
    hidePopup = false
    pcall(StaticPopup_Hide, FORBIDDEN)
end
-- Next frame, so it works whichever of UIParent or us handles the event first.
local RequestHidePopup = EspiUtils.Debounce(HidePopup)

-- The game names the blocked function in these events but not in its popup.
-- Keep the last few in saved variables so a report can say what happened.
local function OnBlocked(event, func)
    func = tostring(func)
    -- A blocked call usually repeats (once per click); keep one entry per
    -- function and count it, so repeats don't push out the other entries.
    local count = 1
    for i, b in ipairs(db.blocked) do
        if b.func == func and b.event == event then
            count = (b.count or 1) + 1
            table.remove(db.blocked, i)
            break
        end
    end
    local entry = {
        event = event,
        func = func,
        count = count,
        when = date("%Y-%m-%d %H:%M:%S"),
        combat = InCombatLockdown() and true or false,
        lastOpened = lastOpened,
        lastOpenedAgo = lastOpenedAt and (GetTime() - lastOpenedAt) or nil,
    }
    table.insert(db.blocked, 1, entry)
    for i = #db.blocked, MAX_BLOCKED + 1, -1 do db.blocked[i] = nil end
    -- The reopen case is still saved above, but stays quiet: no popup, no chat.
    if IsKnownReopenBlock(event, func) then
        hidePopup = true
        RequestHidePopup()
    elseif not reported[func] then
        reported[func] = true
        Print(("the game blocked %s (%s). Last reopened bags: %s, %s. Saved for /espiutils keep blocked.")
            :format(func, event, entry.lastOpened, Ago(entry.lastOpenedAgo)))
    end
end

local function PrintBlocked()
    if #db.blocked == 0 then
        Print("no blocked actions recorded.")
        return
    end
    Print("blocked actions, newest first (/espiutils keep blocked clear to empty):")
    for _, b in ipairs(db.blocked) do
        EspiUtils.Print(("  %s %s %s x%d combat=%s reopened=%s (%s)"):format(b.when, b.event, b.func,
            b.count or 1, tostring(b.combat), b.lastOpened, Ago(b.lastOpenedAgo)))
    end
end

local function PrintStatus()
    if db.enabled then
        local n = #db.want
        Print(("on, keeping %d bag%s open."):format(n, n == 1 and "" or "s"))
    else
        Print("off.")
    end
end

-- Never prints. Returns "nobags" when turned on with no bags open and none saved.
local function SetEnabled(on)
    db.enabled = on and true or false
    -- Whatever is open when you turn it on is what it keeps open. If nothing
    -- is (Escape closed them on the way to Settings), keep the saved set.
    deferred = nil
    if db.enabled then
        local open = Allowed() and Snapshot()
        if open and #open > 0 then
            db.want = open
        elseif #db.want == 0 then
            return "nobags"
        end
        -- Reopen the saved set now (or once bags are allowed), not on the next bag update.
        Reconcile()
    end
end

-- SetEnabled for the slash command: says what happened.
local function SetEnabledAndSay(on)
    if SetEnabled(on) == "nobags" then
        Print("on. No bags are open; open the ones you want kept.")
    else
        PrintStatus()
    end
end

local function SetReagent(on)
    db.reagent = on and true or false
    if db.reagent then
        -- One that is open now is kept open too, like the bags open when the module is turned on.
        if db.enabled and REAGENT_ID and Allowed() and IsBagOpen(REAGENT_ID) and not tContains(db.want, REAGENT_ID) then
            table.insert(db.want, REAGENT_ID)
        end
    else
        -- Stop wanting it; leave it open or closed as it is now.
        for _, list in ipairs({ db.want, deferred or {} }) do
            for i = #list, 1, -1 do
                if list[i] == REAGENT_ID then table.remove(list, i) end
            end
        end
    end
end

EspiUtils.Keep = {
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    SetReagent = SetReagent,
    HasReagentBag = REAGENT_ID ~= nil,
    PrintBlocked = PrintBlocked,
    -- Through the setters: turning it on reopens the saved bags, and dropping the reagent
    -- bag updates the kept set.
    ResetDefaults = function()
        SetReagent(DEFAULTS.reagent)
        SetEnabled(DEFAULTS.enabled)
    end,
    ClearBlocked = function()
        wipe(db.blocked)
        Print("blocked actions cleared.")
    end,
}

-- Everything but this setup is registered after db exists, so nothing else
-- needs to nil-check it.
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == FORBIDDEN or event == "ADDON_ACTION_BLOCKED" then
        if arg1 == ADDON then
            OnBlocked(event, arg2)
        elseif event == FORBIDDEN then
            -- The popup is shared; the one up now is the other addon's. Only
            -- matters while a hide is pending (one frame); otherwise a no-op.
            hidePopup = false
        end
    else
        -- After a loading screen, after combat, and whenever bag sizes change:
        -- sizes read 0 right after login, and a swapped-out bag reads 0 until
        -- the new one is in.
        Reconcile()
    end
end)

function EspiUtils.InitKeepBagsOpen(settings)
    db = settings
    EspiUtils.ApplyDefaults(db, DEFAULTS)
    EspiUtils.SubTable(db, "want")
    EspiUtils.SubTable(db, "blocked")
    events:RegisterEvent("LOADING_SCREEN_DISABLED")
    events:RegisterEvent("BAG_UPDATE_DELAYED")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:RegisterEvent(FORBIDDEN)
    events:RegisterEvent("ADDON_ACTION_BLOCKED")
    HookAll() -- last: hooks can't be removed if something above fails
end

local USAGE = "[on | off | status | blocked | blocked clear]"
EspiUtils.Keep.Usage = USAGE

-- action is already lowercased by the /espiutils dispatcher; value is the text after it.
function EspiUtils.HandleKeepBagsCommand(action, value)
    local alone = value == "" -- only "blocked" takes a second word
    if alone and EspiUtils.HandleToggleCommand(action, function() return db.enabled end,
            SetEnabledAndSay, PrintStatus) then
        return
    elseif action == "blocked" and alone then
        PrintBlocked()
    elseif action == "blocked" and value:lower() == "clear" then
        EspiUtils.Keep.ClearBlocked()
    else
        Print("/espiutils keep " .. USAGE)
        Print("no argument toggles; on keeps the bags open right now")
    end
end

