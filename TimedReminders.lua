local _, EspiUtils = ...

local DISPLAY_SECONDS = 8
local MAX_MINUTES = 180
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
-- Every reminder by its banner key: a built-in one's command, or "custom<id>".
local reminders = {}

local function ValidMinutes(m)
    return EspiUtils.IsWholeInRange(m, 1, MAX_MINUTES)
end

-- Whether the reminder should run. A custom one without a title is an unused or half-filled row;
-- the built-in ones have no title setting.
local function Active(reminder)
    return reminder.settings.enabled and reminder.settings.title ~= ""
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
    reminder.dueAt = nil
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
    if not Active(reminder) then return end
    reminder.settings.lastShown = GetServerTime()
    CancelInterval(reminder)
    Schedule(reminder)
end

-- Pushes the next reminder back by at least the snooze setting (staggering may add more).
-- The saved clock is moved too, so a login in between keeps the snooze. A snooze longer than the
-- interval puts lastShown in the future.
local function Snooze(reminder)
    if not Active(reminder) then return end
    local snooze = EspiUtils.General.GetSnooze()
    reminder.settings.lastShown = GetServerTime() + (snooze - reminder.settings.minutes) * 60
    CancelInterval(reminder)
    Schedule(reminder, snooze * 60)
end

-- The seconds left on the saved clock, or nil when it can't be right: missing, or further ahead
-- than an interval or the longest snooze (a corrupt save, or the clock was changed), which would
-- mute the reminder.
local function SavedDelay(settings)
    if type(settings.lastShown) ~= "number" then return end
    local delay = settings.lastShown + settings.minutes * 60 - GetServerTime()
    if delay <= math.max(settings.minutes, EspiUtils.General.MAX_SNOOZE) * 60 then
        return math.max(0, delay)
    end
end

-- resume keeps the saved clock (login); otherwise the interval starts over.
local function Restart(reminder, resume)
    CancelInterval(reminder)
    if Active(reminder) then
        local delay = resume and SavedDelay(reminder.settings) or nil
        if not delay then
            reminder.settings.lastShown = GetServerTime()
        end
        Schedule(reminder, delay)
    else
        EspiUtils.Banner.Dismiss(reminder.alert.key)
    end
end

local function SetEnabled(reminder, enabled)
    if not enabled or reminder.settings.enabled ~= enabled then
        reminder.settings.enabled = enabled
        Restart(reminder)
    end
end

-- Returns true when minutes was a valid whole number in range.
local function SetMinutes(reminder, minutes)
    if not ValidMinutes(minutes) then return false end
    if reminder.settings.minutes ~= minutes then
        reminder.settings.minutes = minutes
        Restart(reminder)
    end
    return true
end

-- Returns true when the preview was shown.
local function Preview(reminder)
    -- A preview shows even while AFK or in an instance, and leaves the interval alone.
    local alert = CopyTable(reminder.alert)
    alert.onShow, alert.onRightClick = nil, nil
    return EspiUtils.Banner.Preview(alert)
end

-- Adds a reminder, not started yet (Restart). settings: its saved table.
local function NewReminder(key, settings, title, text, icon)
    local reminder = { settings = settings }
    -- Left-click dismisses the banner; right-click also delays the next reminder.
    reminder.alert = {
        key = key,
        title = title,
        text = text,
        icon = icon,
        duration = DISPLAY_SECONDS,
        timed = true, -- waits while AFK, obeys "hide in instances"
        hold = true,  -- and waits as long as it takes
        onShow = function() Shown(reminder) end,
        onRightClick = function() Snooze(reminder) end,
    }
    reminders[key] = reminder
    return reminder
end

local function Defaults(definition)
    return { enabled = true, minutes = definition.minutes }
end

-- store: EspiUtilsDB.timedReminders.
function EspiUtils.InitializeTimedReminders(store)
    for _, definition in ipairs(definitions) do
        local saved = EspiUtils.SubTable(store, definition.command)
        EspiUtils.ApplyDefaults(saved, Defaults(definition), { valid = { minutes = ValidMinutes } })
        local reminder = NewReminder(definition.command, saved, definition.title, definition.detail, definition.icon)
        reminder.definition = definition
        Restart(reminder, true)
    end
end

-- API shared by the slash command and the options screen. All but List and MAX_MINUTES need
-- the module to be ready (EspiUtils.ready.timed).
local Timed = { MAX_MINUTES = MAX_MINUTES }
EspiUtils.Timed = Timed

function Timed.List()
    return definitions
end

function Timed.Get(command)
    return reminders[command].settings
end

function Timed.SetEnabled(command, enabled)
    SetEnabled(reminders[command], enabled)
end

-- Returns true when minutes was a valid whole number in range.
function Timed.SetMinutes(command, minutes)
    return SetMinutes(reminders[command], minutes)
end

-- The snooze is a general setting, but it sits on this page, so the page's reset covers it.
-- Custom reminders are left alone: a reset must not delete what the player typed.
function Timed.Reset()
    EspiUtils.General.SetSnooze(EspiUtils.General.DEFAULT_SNOOZE)
    for _, definition in ipairs(definitions) do
        local reminder = reminders[definition.command]
        EspiUtils.ApplyDefaults(reminder.settings, Defaults(definition), { overwrite = true })
        Restart(reminder)
    end
end

-- Returns true when the preview was shown.
function Timed.Test(command)
    return Preview(reminders[command])
end

function EspiUtils.HandleTimedReminderCommand(command, action, value)
    local reminder = reminders[command]
    local saved, label = reminder.settings, reminder.definition.label
    EspiUtils.HandleReminderCommand({
        label = label, command = command,
        enabled = function() return saved.enabled end,
        setEnabled = function(on) Timed.SetEnabled(command, on) end,
        preview = function() return Timed.Test(command) end,
        statusDetail = function() return ("Interval: %d min."):format(saved.minutes) end,
        valueWord = "interval", valueUsage = "interval <minutes>",
        setValue = function(minutes) return Timed.SetMinutes(command, minutes) end,
        valueSet = function(minutes) return ("%s interval set to %d min."):format(label, minutes) end,
        valueError = ("Enter a whole number from 1 to %d minutes."):format(MAX_MINUTES),
    }, action, value)
end

-- Custom reminders -------------------------------------------------------------

-- Up to MAX_CUSTOM reminders the player writes, shared by all characters and counted account-wide.
-- They run on the same reminder object as the built-in ones.
local MAX_CUSTOM = 5
local MAX_TITLE, MAX_TEXT = 30, 60 -- characters, not bytes
local CUSTOM_MINUTES = 30
local CUSTOM_DEFAULTS = { minutes = CUSTOM_MINUTES, enabled = true }
local CUSTOM_ICON = "Interface\\Icons\\INV_Misc_Note_01"
-- EspiUtilsAccountDB.customReminders: { id, title, text, minutes, enabled, lastShown } by id. The
-- id (1 to MAX_CUSTOM) is the settings row and stays with the entry. Title and text are saved as
-- typed and only escaped for display. An entry with a text but no title is a half-filled row:
-- kept, but it never runs.
local customList

-- The first max characters of text. Bytes 128 to 191 continue a UTF-8 character, so the cut is
-- always made in front of a byte that starts one.
local function CutText(text, max)
    local count = 0
    for i = 1, #text do
        local byte = text:byte(i)
        if byte < 128 or byte > 191 then
            count = count + 1
            if count > max then return text:sub(1, i - 1) end
        end
    end
    return text
end

-- One line without control characters or outer spaces, at most max characters; "" for anything
-- but a string. Matches plain spaces, since %s can match part of an accented letter.
local function CleanText(text, max)
    if type(text) ~= "string" then return "" end
    text = text:gsub("[%z\1-\31\127]+", " "):gsub("^ +", "")
    return (CutText(text, max):gsub(" +$", ""))
end

local function CustomKey(id)
    return "custom" .. id
end

local function IsBlank(entry)
    return entry.title == "" and entry.text == ""
end

-- Cleans the saved list in place: every entry gets a valid value for each field, blank ones are
-- dropped, and one whose id is invalid or taken moves to a free one while there is any.
local function SanitizeCustom(list)
    local keys, byID, homeless = {}, {}, {}
    for key in pairs(list) do
        if type(key) == "number" then keys[#keys + 1] = key end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local entry = list[key]
        if type(entry) == "table" then
            entry.title = CleanText(entry.title, MAX_TITLE)
            entry.text = CleanText(entry.text, MAX_TEXT)
            EspiUtils.ApplyDefaults(entry, CUSTOM_DEFAULTS, { typed = true, valid = { minutes = ValidMinutes } })
            if type(entry.lastShown) ~= "number" then entry.lastShown = nil end
            if not IsBlank(entry) then
                if EspiUtils.IsWholeInRange(entry.id, 1, MAX_CUSTOM) and not byID[entry.id] then
                    byID[entry.id] = entry
                else
                    homeless[#homeless + 1] = entry
                end
            end
        end
    end
    for key in pairs(list) do list[key] = nil end
    for id = 1, MAX_CUSTOM do
        local entry = byID[id] or table.remove(homeless, 1)
        if entry then
            entry.id = id
            list[#list + 1] = entry
        end
    end
end

-- API shared by the slash command and the options screen. It needs the module to be ready
-- (EspiUtils.ready.custom). Text goes in and out as the player typed it: see Escape.
local Custom = {
    MAX = MAX_CUSTOM, MAX_TITLE = MAX_TITLE, MAX_TEXT = MAX_TEXT,
    MAX_MINUTES = MAX_MINUTES, DEFAULT_MINUTES = CUSTOM_MINUTES,
}
EspiUtils.CustomReminders = Custom

-- For showing text in the banner, chat or an edit box: "|" would start a color, link or texture.
function Custom.Escape(text)
    return (text:gsub("|", "||"))
end

-- What the player typed: edit boxes, chat's included, return a typed "|" as "||".
function Custom.Unescape(text)
    return (text:gsub("||", "|"))
end

local function StartCustom(entry, resume)
    local reminder = NewReminder(CustomKey(entry.id), entry, Custom.Escape(entry.title),
        Custom.Escape(entry.text), CUSTOM_ICON)
    Restart(reminder, resume)
    return reminder
end

-- store: EspiUtilsAccountDB.customReminders.
function EspiUtils.InitializeCustomReminders(store)
    SanitizeCustom(store)
    customList = store
    for _, entry in ipairs(store) do StartCustom(entry, true) end
end

local function FindCustom(id)
    return EspiUtils.IsWholeInRange(id, 1, MAX_CUSTOM) and reminders[CustomKey(id)] or nil
end

-- The reminder in row id, made with an empty title (so not running) when the row is unused.
local function EnsureCustom(id)
    local reminder = FindCustom(id)
    if reminder then return reminder end
    local entry = { id = id, title = "", text = "" }
    EspiUtils.ApplyDefaults(entry, CUSTOM_DEFAULTS)
    customList[#customList + 1] = entry
    table.sort(customList, function(a, b) return a.id < b.id end)
    return StartCustom(entry)
end

-- The saved entry of row id, nil when unused. Its title is "" while the row is half filled.
function Custom.Get(id)
    local reminder = FindCustom(id)
    return reminder and reminder.settings
end

-- Adding or removing the title starts or stops the reminder; other edits leave the interval alone.
function Custom.SetTitle(id, title)
    title = CleanText(title, MAX_TITLE)
    if title == "" and not FindCustom(id) then return end
    local reminder = EnsureCustom(id)
    local before = reminder.settings.title
    reminder.settings.title = title
    reminder.alert.title = Custom.Escape(title)
    if (before == "") ~= (title == "") then Restart(reminder) end
end

function Custom.SetText(id, text)
    text = CleanText(text, MAX_TEXT)
    if text == "" and not FindCustom(id) then return end
    local reminder = EnsureCustom(id)
    reminder.settings.text = text
    reminder.alert.text = Custom.Escape(text)
end

-- Returns true when minutes was a valid whole number in range.
function Custom.SetMinutes(id, minutes)
    if not ValidMinutes(minutes) then return false end
    return SetMinutes(EnsureCustom(id), minutes)
end

-- Does nothing for an unused row.
function Custom.SetEnabled(id, enabled)
    local reminder = FindCustom(id)
    if reminder then SetEnabled(reminder, enabled) end
end

-- Deletes the reminder and frees its row.
function Custom.Clear(id)
    local reminder = FindCustom(id)
    if not reminder then return end
    for i, entry in ipairs(customList) do
        if entry == reminder.settings then
            table.remove(customList, i)
            break
        end
    end
    reminders[reminder.alert.key] = nil
    -- Off, so a callback the banner still holds can't start it again.
    reminder.settings.enabled = false
    Restart(reminder)
end

-- Adds a running reminder in the first unused row. Returns its entry, or nil when all are in use.
-- minutes and title must be valid (title not blank once cleaned).
local function AddCustom(minutes, title)
    for id = 1, MAX_CUSTOM do
        local entry = Custom.Get(id)
        if not entry or IsBlank(entry) then
            Custom.Clear(id) -- a blank row may still hold minutes or be off
            Custom.SetMinutes(id, minutes)
            Custom.SetTitle(id, title)
            return Custom.Get(id)
        end
    end
end

-- Returns true when the preview was shown. The row must have an entry.
function Custom.Test(id)
    return Preview(FindCustom(id))
end

local CUSTOM_USAGE = "[list | add <minutes> <title> | del <n> | on <n> | off <n> | test <n>]"
Custom.Usage = CUSTOM_USAGE

local function PrintCustomList()
    if #customList == 0 then
        EspiUtils.Print("No custom reminders. Add one with /espiutils custom add <minutes> <title>.")
        return
    end
    for _, entry in ipairs(customList) do
        local title = entry.title == "" and "(no title, not running)" or Custom.Escape(entry.title)
        EspiUtils.Print(("%d. %s: every %d min, %s.%s"):format(entry.id, title, entry.minutes,
            EspiUtils.OnOff(entry.enabled), entry.text ~= "" and " " .. Custom.Escape(entry.text) or ""))
    end
end

local function HandleAdd(value)
    local minutes, title = value:match("^(%S+) +(.+)$")
    title = CleanText(title and Custom.Unescape(title), MAX_TITLE)
    minutes = minutes and tonumber(minutes)
    if title == "" then
        EspiUtils.Print("Use /espiutils custom add <minutes> <title>.")
    elseif not ValidMinutes(minutes) then
        EspiUtils.Print(("Enter a whole number from 1 to %d minutes."):format(MAX_MINUTES))
    else
        local entry = AddCustom(minutes, title)
        if entry then
            EspiUtils.Print(("Custom reminder %d added: %s, every %d min."):format(entry.id,
                Custom.Escape(entry.title), entry.minutes))
        else
            EspiUtils.Print(("All %d custom reminders are in use. Delete one with /espiutils custom del <n>."):format(MAX_CUSTOM))
        end
    end
end

-- The commands that take a reminder's number.
local CUSTOM_ACTIONS = {
    del = function(id)
        Custom.Clear(id)
        EspiUtils.Print(("Custom reminder %d deleted."):format(id))
    end,
    test = function(id)
        if not Custom.Test(id) then EspiUtils.PrintPreviewBlocked() end
    end,
}
for word, enabled in pairs({ on = true, off = false }) do
    CUSTOM_ACTIONS[word] = function(id)
        Custom.SetEnabled(id, enabled)
        EspiUtils.Print(("Custom reminder %d %s."):format(id, enabled and "enabled" or "disabled"))
    end
end

function EspiUtils.HandleCustomReminderCommand(action, value)
    local run = CUSTOM_ACTIONS[action]
    if action == "" or action == "list" then
        PrintCustomList()
    elseif action == "add" then
        HandleAdd(value)
    elseif run then
        local entry = Custom.Get(tonumber(value))
        if not entry then
            EspiUtils.Print("No custom reminder has that number. See /espiutils custom list.")
        elseif entry.title == "" and (action == "on" or action == "test") then
            EspiUtils.Print(("Custom reminder %d needs a title first."):format(entry.id))
        else
            run(entry.id)
        end
    else
        EspiUtils.Print("Use /espiutils custom " .. CUSTOM_USAGE .. ".")
    end
end
