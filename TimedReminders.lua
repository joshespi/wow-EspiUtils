local _, EspiUtils = ...

local DISPLAY_SECONDS = 8
local MAX_MINUTES = 180
local SNOOZE_MINUTES = 5
local STAGGER_SECONDS = 120
local definitions = {
    {
        command = "posture",
        label = "Posture", -- short name for chat messages
        title = "Posture check",
        detail = "Sit tall and relax your shoulders.",
        icon = "Interface\\Icons\\INV_Misc_PocketWatch_01",
        minutes = 40,
    },
    {
        command = "water",
        label = "Water",
        title = "Drink water",
        detail = "Take a sip of water.",
        icon = "Interface\\Icons\\INV_Drink_07",
        minutes = 25,
    },
    {
        command = "standup",
        label = "Stand up",
        title = "Stand up",
        detail = "Stand up and stretch your legs.",
        icon = "Interface\\Icons\\Ability_Rogue_Sprint",
        minutes = 60,
    },
}
local reminders = {}

local function ValidMinutes(m)
    return EspiUtils.IsWholeInRange(m, 1, MAX_MINUTES)
end

local Fire

-- Pushes due later until no other reminder is due within STAGGER_SECONDS,
-- so reminders with the same interval or clock don't all fire at once.
-- due is compared with the very sum it is set to. Testing the difference instead could round to
-- just under STAGGER_SECONDS and set the same due again, forever.
local function Staggered(reminder, due)
    local moved = true
    while moved do
        moved = false
        for _, other in pairs(reminders) do
            if other ~= reminder and other.dueAt
                and due > other.dueAt - STAGGER_SECONDS and due < other.dueAt + STAGGER_SECONDS then
                due = other.dueAt + STAGGER_SECONDS
                moved = true
            end
        end
    end
    return due
end

local function Schedule(reminder, delay)
    local now = GetTime()
    reminder.dueAt = Staggered(reminder, now + (delay or reminder.settings.minutes * 60))
    reminder.intervalTimer = C_Timer.NewTimer(reminder.dueAt - now, function()
        reminder.intervalTimer = nil
        reminder.dueAt = nil
        Fire(reminder)
    end)
end

local function CancelInterval(reminder)
    if reminder.intervalTimer then
        reminder.intervalTimer:Cancel()
        reminder.intervalTimer = nil
    end
end

-- Pushes the reminder; the banner holds it while alerts are blocked (AFK, combat,
-- instances). The interval keeps running meanwhile, as a fallback should the held alert be
-- replaced (a preview), and restarts from when it actually shows (Shown).
function Fire(reminder)
    EspiUtils.Banner.Push(reminder.alert)
    Schedule(reminder)
end

-- The next interval counts from now. lastShown is saved so that short play sessions still
-- get their reminders, and one still held at logout shows soon after the next login.
local function Shown(reminder)
    if not reminder.settings.enabled then return end
    reminder.settings.lastShown = GetServerTime()
    CancelInterval(reminder)
    Schedule(reminder)
end

-- Pushes the next reminder back by at least SNOOZE_MINUTES (staggering may add more).
local function Snooze(reminder)
    CancelInterval(reminder)
    Schedule(reminder, SNOOZE_MINUTES * 60)
end

-- resume keeps the saved clock (login); otherwise the interval starts over.
local function Restart(reminder, resume)
    CancelInterval(reminder)
    reminder.dueAt = nil
    if reminder.settings.enabled then
        local delay
        local last = reminder.settings.lastShown
        if resume and type(last) == "number" then
            delay = math.max(0, last + reminder.settings.minutes * 60 - GetServerTime())
        else
            reminder.settings.lastShown = GetServerTime()
        end
        Schedule(reminder, delay)
    else
        EspiUtils.Banner.Dismiss(reminder.alert.key)
    end
end

local function Defaults(definition)
    return { enabled = true, minutes = definition.minutes }
end

function EspiUtils.InitializeTimedReminders(settings)
    local store = EspiUtils.SubTable(settings, "timedReminders")
    for _, definition in ipairs(definitions) do
        local saved = EspiUtils.SubTable(store, definition.command)
        EspiUtils.ApplyDefaults(saved, Defaults(definition), { valid = { minutes = ValidMinutes } })
        local reminder = { settings = saved, definition = definition }
        -- Left-click dismisses the banner; right-click also delays the next reminder.
        reminder.alert = {
            key = definition.command,
            title = definition.title,
            text = definition.detail,
            icon = definition.icon,
            duration = DISPLAY_SECONDS,
            timed = true, -- waits while AFK, obeys "hide in instances"
            hold = true,  -- and waits as long as it takes
            onShow = function() Shown(reminder) end,
            onRightClick = function()
                if saved.enabled then Snooze(reminder) end
            end,
        }
        reminders[definition.command] = reminder
        Restart(reminder, true)
    end
end

-- API shared by the slash command and the options screen.
local Timed = { MAX_MINUTES = MAX_MINUTES }
EspiUtils.Timed = Timed

function Timed.List()
    return definitions
end

function Timed.Get(command)
    local reminder = reminders[command]
    return reminder and reminder.settings
end

function Timed.SetEnabled(command, enabled)
    local reminder = reminders[command]
    if not reminder then return end
    if not enabled or reminder.settings.enabled ~= enabled then
        reminder.settings.enabled = enabled
        Restart(reminder)
    end
end

-- Returns true when minutes was a valid whole number in range.
function Timed.SetMinutes(command, minutes)
    local reminder = reminders[command]
    if not reminder or not ValidMinutes(minutes) then
        return false
    end
    if reminder.settings.minutes ~= minutes then
        reminder.settings.minutes = minutes
        Restart(reminder)
    end
    return true
end

function Timed.Reset()
    for _, definition in ipairs(definitions) do
        local reminder = reminders[definition.command]
        if reminder then
            EspiUtils.ApplyDefaults(reminder.settings, Defaults(definition), { overwrite = true })
            Restart(reminder)
        end
    end
end

-- Returns true when the preview was shown.
function Timed.Test(command)
    local reminder = reminders[command]
    if not reminder then return false end
    -- A preview shows even while AFK or in an instance, and leaves the interval alone.
    local alert = CopyTable(reminder.alert)
    alert.onShow = nil
    return EspiUtils.Banner.Preview(alert)
end

function EspiUtils.HandleTimedReminderCommand(command, action, value)
    local reminder = reminders[command]
    if not reminder then
        EspiUtils.Print(("the %s reminder didn't load; /reload to try again."):format(command))
        return
    end
    local saved, label = reminder.settings, reminder.definition.label
    reminder.slash = reminder.slash or {
        label = label, command = command,
        enabled = function() return saved.enabled end,
        setEnabled = function(on) Timed.SetEnabled(command, on) end,
        preview = function() return Timed.Test(command) end,
        statusDetail = function() return ("Interval: %d min."):format(saved.minutes) end,
        valueWord = "interval", valueUsage = "interval <minutes>",
        setValue = function(minutes) return Timed.SetMinutes(command, minutes) end,
        valueSet = function(minutes) return ("%s interval set to %d min."):format(label, minutes) end,
        valueError = ("Enter a whole number from 1 to %d minutes."):format(MAX_MINUTES),
    }
    EspiUtils.HandleReminderCommand(reminder.slash, action, value)
end
