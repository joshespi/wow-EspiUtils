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
-- o.ready(): false while the reminder cannot work (missing APIs, no tracked buffs).
-- o.track(): runs on every update and visibility change once ready, before the hide checks
--   (aura event registration).
-- o.evaluate(): the module's state logic, run only when the banner can show it. Returns
--   text (nil hides the alert), icon (nil: o.icon) and delay (seconds until the next check, nil: none).
-- o.canPreview(): optional extra gate for the preview.
-- o.previewNote: optional text added to the "preview available" message.
-- Returns the settings API used by the slash command and the options screen, plus
-- Update, Hide, RequestUpdate (debounced Update) and OnRestrictionChanged for the module's events,
-- and Load and Start for its setup at login.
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
        if not o.ready() then
            api.Hide()
            return
        end
        o.track() -- follows SetEnabled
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
        if not o.ready() then return end
        o.track()
        if event == "PLAYER_ENTERING_WORLD" or (canShow ~= couldShow and IsPlayerInWorld()) then
            couldShow = canShow
            api.Update()
        end
    end)

    -- settings: this reminder's saved table (EspiUtilsDB.food or .rebuff). Returns it, and whether
    -- the client has the APIs that read auras; without them it can never work.
    -- SavedVariables can be hand-edited or corrupt: fall back to defaults.
    function api.Load(settings)
        EspiUtils.ApplyDefaults(settings, o.defaults, { valid = {
            lead = function(v) return EspiUtils.IsWholeInRange(v, 0, o.maxLead) end,
        } })
        local supported = C_Spell and C_Spell.GetSpellName and C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName
        return settings, supported and true or false
    end

    -- Call once o.ready() is true: starts aura tracking, registers the module's events on its
    -- frame in the order listed (skipping any this client doesn't have), runs registered() (optional), then updates for the first time.
    -- PLAYER_ENTERING_WORLD and the other visibility events arrive through the banner's listener.
    function api.Start(frame, events, registered)
        o.track()
        for _, event in ipairs(events) do pcall(frame.RegisterEvent, frame, event) end
        if registered then registered() end
        if IsPlayerInWorld() then api.Update() end
    end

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
    EspiUtils.HandleReminderCommand({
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
    }, action, value)
end
