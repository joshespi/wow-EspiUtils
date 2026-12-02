local _, EspiUtils = ...

-- Shared reminder state and helpers. The banner itself (frame, queue, position, and the
-- decision whether an alert may show) lives in Banner.lua.

local general = {} -- EspiUtils.InitGeneral replaces it with the saved settings
local RAID_WARNING_SOUND_ID = 8959 -- SOUNDKIT.RAID_WARNING, for clients without SOUNDKIT

-- General settings (EspiUtilsAccountDB.general), shared by every reminder -----------

local GENERAL_DEFAULTS = {
    sound = false,              -- play a sound when a reminder appears
    hideMounted = false,        -- hide reminders while mounted
    hidePvP = false,            -- hide reminders in battlegrounds and arenas
    timedHideInstances = false, -- hide the timed reminders (posture, water, stand up) inside instances
}

EspiUtils.General = {
    GetSettings = function() return general end,
    Set = function(key, value)
        if GENERAL_DEFAULTS[key] == nil then return end
        general[key] = value and true or false
        EspiUtils.Banner.Refresh()
    end,
    Reset = function()
        EspiUtils.ApplyDefaults(general, GENERAL_DEFAULTS, { overwrite = true })
        EspiUtils.Banner.Refresh()
    end,
    PlaySound = function()
        PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or RAID_WARNING_SOUND_ID)
    end,
}

-- store: EspiUtilsAccountDB.general. Anything that is not a boolean falls back to its default.
function EspiUtils.InitGeneral(store)
    EspiUtils.ApplyDefaults(store, GENERAL_DEFAULTS, { typed = true })
    general = store
end

-- Shared pieces of the Food and Rebuff reminders ------------------------------------
-- o.key, o.title, o.icon: the banner alert's key, title and default icon.
-- o.command: the slash command word; o.label: "Food"; o.defaults: saved defaults; o.maxLead.
-- o.settings(): the saved table (nil before load).
-- o.ready(): false while the reminder cannot work (missing APIs, no tracked buffs); optional.
-- o.track(): runs on every update and visibility change once ready, before the hide checks
--   (aura event registration); optional.
-- o.evaluate(): the module's state logic, run only when the banner can show it. Returns
--   text (nil hides the alert), icon (nil: o.icon) and delay (seconds until the next check, nil: none).
-- o.canPreview(): optional extra gate for the preview.
-- o.previewNote: optional text added to the "preview available" message.
-- Returns the settings API used by the slash command and the options screen, plus
-- Update, Hide, RequestUpdate (debounced Update) and OnRestrictionChanged for the module's events.
function EspiUtils.NewBuffReminderAPI(o)
    local api = { MAX_LEAD = o.maxLead, GetSettings = o.settings }
    o.api = api
    local timer, lastIcon

    local function CancelTimer()
        if timer then
            timer:Cancel()
            timer = nil
        end
    end

    local function Alert(text, icon)
        return { key = o.key, title = o.title, text = text, icon = icon or o.icon }
    end

    function api.Hide()
        lastIcon = nil
        EspiUtils.Banner.Dismiss(o.key)
    end

    -- While the banner can't show it (combat, hide options), skip the scans and the countdown;
    -- the banner's visibility listener runs this again once it can.
    function api.Update()
        CancelTimer()
        if o.ready and not o.ready() then
            api.Hide()
            return
        end
        if o.track then o.track() end -- follows SetEnabled
        local settings = o.settings()
        if not settings.enabled or (settings.hideResting and IsResting()) or not EspiUtils.Banner.CanShow() then
            api.Hide()
            return
        end
        local text, icon, delay = o.evaluate()
        if text then
            -- Countdown ticks edit the showing alert in place; a new icon (another buff) needs a Push.
            local resolved = icon or o.icon
            if not (resolved == lastIcon and EspiUtils.Banner.Update(o.key, text)) then
                EspiUtils.Banner.Push(Alert(text, icon))
            end
            lastIcon = resolved
        else
            api.Hide()
        end
        if delay then
            timer = C_Timer.NewTimer(math.max(0.05, delay), api.Update)
        end
    end
    api.RequestUpdate = EspiUtils.Debounce(api.Update, 0.2)

    -- This event can run just before the new restriction is enforced.
    function api.OnRestrictionChanged()
        api.Hide()
        C_Timer.After(0, api.Update)
    end

    -- Rescan only when the banner's answer changed (combat, death, mounting with "Hide while
    -- mounted", ...) or on entering the world; the module's own events and the timer cover the rest.
    local couldShow
    EspiUtils.Banner.OnVisibilityChanged(function(event, canShow)
        if o.ready and not o.ready() then return end
        if o.track then o.track() end
        if event == "PLAYER_ENTERING_WORLD" or (canShow ~= couldShow and IsPlayerInWorld()) then
            couldShow = canShow
            api.Update()
        end
    end)

    function api.SetEnabled(enabled)
        o.settings().enabled = enabled and true or false
        api.Update()
    end
    function api.SetHideResting(hide)
        o.settings().hideResting = hide and true or false
        api.Update()
    end
    -- true when seconds is a whole number from 0 to MAX_LEAD
    function api.SetLead(seconds)
        if not EspiUtils.IsWholeInRange(seconds, 0, o.maxLead) then
            return false
        end
        o.settings().lead = seconds
        api.Update()
        return true
    end
    -- Shows the reminder for 5 seconds, ignoring the hide options; false when in combat or
    -- dead (or the module can't show one).
    function api.Preview()
        if o.canPreview and not o.canPreview() then return false end
        if not EspiUtils.Banner.Preview(Alert("Preview")) then return false end
        lastIcon = nil -- the next update replaces the preview instead of editing its text
        CancelTimer()
        timer = C_Timer.NewTimer(5, api.Update)
        return true
    end
    function api.ResetDefaults()
        EspiUtils.ApplyDefaults(o.settings(), o.defaults, { overwrite = true })
        api.Update()
    end
    return api
end

-- Slash command shared by the Food, Rebuff and timed reminders: on, off, status, test and one
-- number setting. r:
--   label ("Food"), command (the slash word), enabled(), setEnabled(on), preview() -> false
--   when blocked, previewNote (optional), statusDetail() -> the text after "<label> reminders on.",
--   valueWord ("lead"), valueUsage ("lead <seconds>"), setValue(n) -> true when valid,
--   valueSet(n) -> the confirmation, valueError: the message for a bad number.
function EspiUtils.HandleReminderCommand(r, action, value)
    local Print = EspiUtils.Print
    if action == "on" or action == "off" then
        r.setEnabled(action == "on")
        Print(("%s reminders %s."):format(r.label, r.enabled() and "enabled" or "disabled"))
    elseif action == r.valueWord then
        local n = tonumber(value)
        Print(r.setValue(n) and r.valueSet(n) or r.valueError)
    elseif action == "test" then
        if not r.preview() then EspiUtils.PrintPreviewBlocked(r.previewNote) end
    elseif action == "" or action == "status" then
        Print(("%s reminders %s. %s"):format(r.label, r.enabled() and "enabled" or "disabled", r.statusDetail()))
    else
        Print(("Use /espiutils %s [on | off | status | %s | test]."):format(r.command, r.valueUsage))
    end
end

-- Slash command shared by Food and Rebuff. o as above (o.api is set by
-- NewBuffReminderAPI), plus o.statusExtra() (optional text appended to the status line).
function EspiUtils.HandleBuffReminderCommand(o, action, value)
    local api = o.api
    if not api.GetSettings() then return end
    o.slash = o.slash or {
        label = o.label, command = o.command,
        enabled = function() return api.GetSettings().enabled end,
        setEnabled = api.SetEnabled,
        preview = api.Preview, previewNote = o.previewNote,
        statusDetail = function()
            local lead = api.GetSettings().lead
            return ("Expiry warning: %s.%s"):format(lead > 0 and ("%d seconds"):format(lead) or "off",
                o.statusExtra and o.statusExtra() or "")
        end,
        valueWord = "lead", valueUsage = "lead <seconds>",
        setValue = api.SetLead,
        valueSet = function(seconds)
            return seconds == 0 and "Missing-buff reminders only." or ("Expiry warning set to %d seconds."):format(seconds)
        end,
        valueError = ("Enter a whole number from 0 to %d. Use 0 for missing-buff reminders only."):format(o.maxLead),
    }
    EspiUtils.HandleReminderCommand(o.slash, action, value)
end

-- The on / off / status words of a module's slash command; no word toggles. set and status
-- say what happened. Returns false when action is none of these.
function EspiUtils.HandleToggleCommand(action, get, set, status)
    if action == "" then
        set(not get())
    elseif action == "on" or action == "off" then
        set(action == "on")
    elseif action == "status" then
        status()
    else
        return false
    end
    return true
end

-- Previews ignore the hide options but still wait for a calm moment.
function EspiUtils.CanPreviewReminder()
    return not InCombatLockdown() and not UnitIsDeadOrGhost("player")
end

-- note: optional text before the full stop (", for classes with tracked buffs").
function EspiUtils.PrintPreviewBlocked(note)
    EspiUtils.Print("Preview available while alive and out of combat" .. (note or "") .. ".")
end

function EspiUtils.Print(message)
    print("|cffefbd68Espi Utils|r " .. message)
end

-- A Print that tags each line with a colored module label.
function EspiUtils.Printer(label, color)
    local tag = ("|cff%s%s:|r "):format(color, label)
    return function(message)
        EspiUtils.Print(tag .. message)
    end
end

local WHITE = { 1, 1, 1 }

-- Tooltip on owner: title, then any further lines, all wrapped. No title: none.
-- A line is a string (white) or { text, r, g, b }.
function EspiUtils.ShowTooltip(owner, anchor, title, ...)
    if not title then return end
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(title, nil, nil, nil, nil, true)
    for i = 1, select("#", ...) do
        local line = select(i, ...)
        local text, color = line, WHITE
        if type(line) == "table" then text, color = line[1], { line[2], line[3], line[4] } end
        GameTooltip:AddLine(text, color[1], color[2], color[3], true)
    end
    GameTooltip:Show()
end

local function HideTooltip()
    GameTooltip:Hide()
end

-- Shows a tooltip while the mouse is over widget. content: a string, or a function run on
-- each hover that returns the title and further lines (nothing: no tooltip).
function EspiUtils.SetTooltip(widget, content, anchor)
    widget:SetScript("OnEnter", function(self)
        if type(content) == "function" then
            EspiUtils.ShowTooltip(self, anchor, content())
        else
            EspiUtils.ShowTooltip(self, anchor, content)
        end
    end)
    widget:SetScript("OnLeave", HideTooltip)
end

function EspiUtils.OnOff(on)
    return on and "on" or "off"
end

-- Countdown text for a remaining time ("4:05"), and the delay until the text next changes.
function EspiUtils.FormatCountdown(remaining)
    local seconds = math.ceil(remaining)
    return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60), remaining - seconds + 1
end

function EspiUtils.IsWholeInRange(value, min, max)
    return type(value) == "number" and value >= min and value <= max and value % 1 == 0
end

-- Fills keys missing from db. opts (optional):
--   overwrite: reset every key to its default.
--   typed: also reset values whose type differs from the default's (hand-edited saves).
--   valid: { key = fn(value) }; a key whose value fails its fn is reset to the default too.
function EspiUtils.ApplyDefaults(db, defaults, opts)
    local overwrite, typed, valid
    if opts then overwrite, typed, valid = opts.overwrite, opts.typed, opts.valid end
    for k, v in pairs(defaults) do
        if overwrite or db[k] == nil or (typed and type(db[k]) ~= type(v))
            or (valid and valid[k] and not valid[k](db[k])) then
            db[k] = v
        end
    end
end

-- Returns request(): the first call schedules fn after delay seconds (0: next frame); calls
-- made before it runs collapse into that one. The flag clears before fn runs, so fn may request again.
function EspiUtils.Debounce(fn, delay)
    local queued = false
    local function run()
        queued = false
        fn()
    end
    return function()
        if queued then return end
        queued = true
        C_Timer.After(delay or 0, run)
    end
end

-- Runs fn now when out of combat; otherwise once combat ends. Queuing the same key again
-- replaces the earlier fn, so repeats collapse. Each callback runs under xpcall.
local combatQueue = {}
local combatFrame = CreateFrame("Frame")
combatFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local queue = combatQueue
    combatQueue = {}
    for _, fn in pairs(queue) do
        xpcall(fn, geterrorhandler())
    end
end)
function EspiUtils.AfterCombat(key, fn)
    if not InCombatLockdown() then
        fn()
        return
    end
    combatQueue[key] = fn
    combatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local AddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded

-- False only for a name this client doesn't have (its frames are then part of FrameXML).
local function AddOnExists(name)
    if C_AddOns and C_AddOns.DoesAddOnExist then return C_AddOns.DoesAddOnExist(name) end
    local getInfo = C_AddOns and C_AddOns.GetAddOnInfo or GetAddOnInfo
    if not getInfo then return true end
    local _, _, _, _, reason = getInfo(name)
    return reason ~= "MISSING"
end

-- Runs fn once the first of names (a name or a list) has loaded; at once when one already
-- has, when names is nil, or when this client has none of them.
local function OnAddOnLoaded(names, fn)
    local list = {}
    for _, name in ipairs(type(names) == "table" and names or { names }) do
        if AddOnExists(name) then list[#list + 1] = name end
    end
    if #list == 0 then return fn() end
    local done = false
    local function once()
        if done then return end
        done = true
        fn()
    end
    if EventUtil and EventUtil.ContinueOnAddOnLoaded then
        for _, name in ipairs(list) do EventUtil.ContinueOnAddOnLoaded(name, once) end
        return
    end
    for _, name in ipairs(list) do
        if AddOnLoaded(name) then return once() end
    end
    local waiter = CreateFrame("Frame")
    waiter:RegisterEvent("ADDON_LOADED")
    waiter:SetScript("OnEvent", function(self, _, loaded)
        if tContains(list, loaded) then
            self:UnregisterAllEvents()
            once()
        end
    end)
end

-- Runs fn(frame) once getFrame() returns a Blizzard frame: now if it already does, otherwise
-- after ownerAddon loads (a name, a list where the owner differs by client, or nil: already
-- loaded). opts.combat: also wait for the end of combat. If the owner has loaded and there
-- is still no frame, reports once: opts.missing is a message for EspiUtils.Print or a function.
function EspiUtils.WhenFrame(getFrame, ownerAddon, fn, opts)
    opts = opts or {}
    local function try()
        if opts.combat and InCombatLockdown() then
            EspiUtils.AfterCombat(try, try)
            return
        end
        local frame = getFrame()
        if frame then
            fn(frame)
        elseif type(opts.missing) == "function" then
            opts.missing()
        else
            EspiUtils.Print(opts.missing or "couldn't find a Blizzard frame to attach to.")
        end
    end
    if getFrame() then try() else OnAddOnLoaded(ownerAddon, try) end
end

-- store[key] as a table, replacing a missing or non-table value with an empty one.
function EspiUtils.SubTable(store, key)
    if type(store[key]) ~= "table" then store[key] = {} end
    return store[key]
end

-- Game state shared by several modules ------------------------------------------------

EspiUtils.PlayerClass = UnitClassBase and UnitClassBase("player") or select(2, UnitClass("player"))

-- Clients without secret values never hide them.
EspiUtils.IsSecret = issecretvalue or function() return false end

-- True while the client hides aura data from addons.
function EspiUtils.AurasSecret()
    return C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() or false
end

-- Bags --------------------------------------------------------------------------------

-- The last bag ID that holds items: the reagent bag where it exists. Bags run from
-- BACKPACK_CONTAINER (0) to here.
EspiUtils.LAST_BAG = Enum.BagIndex and Enum.BagIndex.ReagentBag or NUM_TOTAL_BAG_FRAMES or NUM_BAG_FRAMES or 4

-- Slot count of a bag, for clients with and without C_Container. 0 for an unknown bag.
local rawNumSlots = C_Container and C_Container.GetContainerNumSlots
    or ContainerFrame_GetContainerNumSlots
    or GetContainerNumSlots
function EspiUtils.NumSlots(bag)
    return rawNumSlots and rawNumSlots(bag) or 0
end

-- Whether any left-hand line of a bag item's tooltip passes test(text). Returns nil when the
-- item's data hasn't loaded yet (worth asking again later), and nil, true when the tooltip API
-- is missing altogether.
function EspiUtils.BagTooltipMatches(bag, slot, test)
    if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil, true end
    local data = C_TooltipInfo.GetBagItem(bag, slot)
    if not (data and data.lines and #data.lines > 0) then return nil end
    for _, line in ipairs(data.lines) do
        local text = line.leftText
        if text and not EspiUtils.IsSecret(text) and test(text) then return true end
    end
    return false
end
