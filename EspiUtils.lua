local addonName, EspiUtils = ...
local Print = EspiUtils.Print

-- Modules ---------------------------------------------------------------------

local function HasEntries(t)
    return next(t) ~= nil
end

local function HasSpells(t)
    for _, list in pairs(type(t.spells) == "table" and t.spells or {}) do
        if type(list) == "table" and #list > 0 then return true end
    end
    return false
end

-- Every module, in init order (the TOC loads the module files before this one).
-- key: also its settings page, where it has one. title: for the messages about a module that is
-- off; plural: the title takes "are". init(saved): starts it, or returns "unsupported", before it
-- registers anything, when the client lacks functions it can't work without. saved: the module's own saved
-- table, <store>[table], created when missing. store: "settings" (this character, EspiUtilsDB) or
-- "account" (EspiUtilsAccountDB). table: its name there; renaming one loses the player's settings.
-- A module without a store gets nothing.
-- legacy: the standalone addon this module replaced. Running both would double-hook the same
-- buttons, so the module stays off while the old addon is enabled.
-- addon: the old addon's name; db: its saved variable;
-- hasData: whether a module table holds real settings. runtime: for a module whose init fills an
-- empty table with defaults, the keys it writes by itself while running, which are not settings the
-- player chose. With it, a table that still holds only those defaults doesn't count as real either.
local MODULES = {
    { key = "food", title = "The food reminder", init = EspiUtils.InitializeFood, store = "settings",
        table = "food" },
    { key = "timed", title = "Timed reminders", plural = true, init = EspiUtils.InitializeTimedReminders,
        store = "settings", table = "timedReminders" },
    -- After timed, and apart from it: a failure here leaves the built-in reminders working.
    { key = "custom", title = "Custom reminders", plural = true, init = EspiUtils.InitializeCustomReminders,
        store = "account", table = "customReminders" },
    { key = "rebuff", title = "Rebuff reminders", plural = true, init = EspiUtils.InitializeRebuff,
        store = "settings", table = "rebuff" },
    { key = "bags", title = "Bag Rules", init = EspiUtils.InitBagRules, store = "account", table = "bags",
        legacy = { addon = "EspiBagRules", db = "EspiBagRulesDB", hasData = HasEntries,
            runtime = { log = true } } },
    { key = "quests", title = "Quest sort", init = EspiUtils.InitializeQuestSort, store = "settings",
        table = "questSort" },
    { key = "materials", title = "Materials", plural = true, init = EspiUtils.InitializeMaterials,
        store = "settings", table = "materials" },
    { key = "mouseover", title = "Mouseover Macros", init = EspiUtils.InitMouseover, store = "account",
        table = "mouseover",
        legacy = { addon = "MouseoverMacros", db = "MouseoverMacrosDB", hasData = HasSpells } },
    { key = "bewsh", title = "Boosh", init = EspiUtils.InitializeBewsh, store = "account", table = "bewsh" },
    { key = "thanks", title = "Buff Thanks", plural = true, init = EspiUtils.InitializeThanks,
        store = "account", table = "thanks" },
    { key = "minimap", title = "The minimap button", init = EspiUtils.InitMinimapButton, store = "account",
        table = "minimap" },
    { key = "options", title = "The settings window",
        init = function() EspiUtils.InitializeOptions() end },
}
local MODULE = {} -- key -> its entry in MODULES
for _, module in ipairs(MODULES) do MODULE[module.key] = module end

-- After loading, every module has one of these. ready: key -> true once init has run.
-- offReason: key -> why it is off, "legacy" (the old addon is enabled), "unsupported" (the client
-- lacks functions it needs) or "error" (init failed).
EspiUtils.ready = {}
EspiUtils.offReason = {}

-- Why a module is off, for chat and its options page.
function EspiUtils.ModuleOffText(key)
    local reason = EspiUtils.offReason[key]
    if reason == "legacy" then
        return ("disable the old %s addon in the AddOns list and /reload."):format(MODULE[key].legacy.addon)
    elseif reason == "unsupported" then
        return ("this client lacks the game functions %s."):format(MODULE[key].plural and "they need" or "it needs")
    end
    return (MODULE[key].plural and "they" or "it")
        .. " failed to start. /reload, and report the error if it comes back."
end

function EspiUtils.PrintModuleOff(key)
    local module = MODULE[key]
    Print(("%s %s off: %s"):format(module.title, module.plural and "are" or "is", EspiUtils.ModuleOffText(key)))
end

local function LegacyEnabled(name)
    local ok, enabled = pcall(function()
        local C = C_AddOns
        if C and C.DoesAddOnExist and not C.DoesAddOnExist(name) then
            return false
        end
        if C and C.GetAddOnEnableState then
            return C.GetAddOnEnableState(name, UnitName("player")) > 0
        end
        return IsAddOnLoaded and IsAddOnLoaded(name) and true or false
    end)
    return ok and enabled
end

-- A copy of a module table without the keys the module writes by itself.
local function WithoutRuntime(settings, runtime)
    local copy = CopyTable(settings)
    for key in pairs(runtime) do copy[key] = nil end
    return copy
end

-- store.legacyDefaults[key] is what init made of a table without real settings, recorded on every
-- load until there are some. The defaults saved by an older version are thus compared with that
-- version's own. Without a record (saved before there was one) the table counts as changed.
local function IsUntouched(module, store, current)
    local runtime = module.legacy.runtime
    local defaults = runtime and type(store.legacyDefaults) == "table" and store.legacyDefaults[module.key]
    return type(defaults) == "table" and EspiUtils.SameValue(WithoutRuntime(current, runtime), defaults)
end

local function RecordDefaults(module, store)
    local key, runtime = module.key, module.legacy.runtime
    if runtime and not store.migrated[key] then
        EspiUtils.SubTable(store, "legacyDefaults")[key] = WithoutRuntime(store[module.table], runtime)
    end
end

-- One-time copy of an old addon's saved variable into store[module.table]. WoW only loads
-- that variable while the old addon is loaded, or from this addon's own saved
-- file (the TOC lists it too) once both were loaded in an earlier session. So it
-- is retried on every load until there is something to copy or the module
-- already has its own settings. Untouched defaults that the copy replaces are kept
-- in store.legacyReplaced[module.key].
local function Migrate(module, store)
    EspiUtils.SubTable(store, "migrated")
    local key, legacy = module.key, module.legacy
    local current = store[module.table]
    if type(current) ~= "table" then
        current = nil
    end
    if not store.migrated[key] then
        local old = _G[legacy.db]
        local real = current and legacy.hasData(current) and not IsUntouched(module, store, current)
        if not real and type(old) == "table" and legacy.hasData(old) then
            if legacy.runtime and current and next(current) ~= nil then
                EspiUtils.SubTable(store, "legacyReplaced")[key] = current
            end
            current = CopyTable(old)
            real = true
            Print(("%s: settings copied from %s."):format(module.title, legacy.addon))
        end
        if real then
            store.migrated[key] = true
            if type(store.legacyDefaults) == "table" then store.legacyDefaults[key] = nil end
        end
    end
    store[module.table] = current or {}
    return store[module.table]
end

-- Starts one module and records the outcome in ready or offReason. A failing one must not stop
-- the rest of the addon from loading. An unsupported one prints nothing until a command asks for it.
-- stores: the saved tables by MODULES' store names.
local function InitModule(module, stores)
    local key, store = module.key, stores[module.store]
    local saved
    if module.legacy then
        -- Nothing is created or copied while the old addon is enabled: its saved data is only
        -- complete once it has run.
        if LegacyEnabled(module.legacy.addon) then
            EspiUtils.offReason[key] = "legacy"
            EspiUtils.PrintModuleOff(key)
            return
        end
        saved = Migrate(module, store)
    elseif store then
        saved = EspiUtils.SubTable(store, module.table)
    end
    local started, result = EspiUtils.SafeCall(module.init, saved)
    -- Right after init, before the player can change anything; also when init failed halfway.
    if module.legacy then RecordDefaults(module, store) end
    if started and result == "unsupported" then
        EspiUtils.offReason[key] = "unsupported"
    elseif started then
        EspiUtils.ready[key] = true
    else
        EspiUtils.offReason[key] = "error"
        Print(("%s failed to start. See the error above."):format(module.title))
    end
end

-- Commands ----------------------------------------------------------------------

local function GetVersion()
    local get = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
    return get and get(addonName, "Version") or "unknown"
end

local function HandleMove(action)
    if action == "" then
        EspiUtils.Banner.ToggleMove()
    elseif action == "reset" then
        EspiUtils.Banner.ResetPosition()
    else
        Print("Use /espiutils move [reset].")
    end
end

local function HandleMinimap(action)
    local button = EspiUtils.MinimapButton
    if action == "reset" then
        button.ResetPosition()
        Print("Minimap button moved back to its default position.")
        return
    end
    if action == "show" or action == "hide" then
        button.SetShown(action == "show")
    elseif action ~= "" then
        Print("Use /espiutils minimap [show | hide | reset].")
        return
    end
    Print("Minimap button: " .. (button.GetSettings().hide and "hidden" or "shown") .. ".")
end

local function HandleSound(action)
    local general = EspiUtils.General
    if action == "on" or action == "off" then
        general.Set("sound", action == "on")
    elseif action == "next" then
        general.NextSound()
    elseif action ~= "" and action ~= "status" then
        Print("Use /espiutils sound [on | off | next | status].")
        return
    end
    Print(("Alert sound: %s (%s)."):format(EspiUtils.OnOff(general.GetSettings().sound), general.SoundLabel()))
end

local function HandleClick(action)
    local general = EspiUtils.General
    if action == "on" or action == "off" then
        general.Set("clickFix", action == "on")
    elseif action ~= "" and action ~= "status" then
        Print("Use /espiutils click [on | off | status].")
        return
    end
    Print(("Click an alert to fix it: %s."):format(EspiUtils.OnOff(general.GetSettings().clickFix)))
end

local function HandleSnooze(action)
    local general = EspiUtils.General
    if action ~= "" and not general.SetSnooze(tonumber(action)) then
        Print(("Enter a whole number from 1 to %d minutes."):format(general.MAX_SNOOZE))
        return
    end
    Print(("Right-click snoozes posture, water and stand up for %d min."):format(general.GetSnooze()))
    if EspiUtils.ready.custom then Print("Your custom reminders use the same snooze.") end
end

-- What COMMANDS reads from the module files while loading has a fallback: a file that failed to
-- load must not stop the rest of the addon.

-- A module's bracketed usage text, from its module table.
local function Usage(key)
    local module = EspiUtils[key]
    return module and module.Usage or ""
end

local timedWords = {}
for _, definition in ipairs(EspiUtils.Timed and EspiUtils.Timed.List() or {}) do
    timedWords[#timedWords + 1] = definition.command
end

-- /espiutils <word> ..., in help order. names: the words that run it. run(action, value, word):
-- action is the lowercased second word, value the text after it, with its case kept, word the
-- lowercased command word. usage: its help line, after "/espiutils ". options: the settings page that
-- "/espiutils <word> options" (or config) opens. module: the MODULES key that has to be ready
-- for the command to run; nil: the options one, if any. The handlers can assume it is.
local COMMANDS = {
    { names = { "options", "config", "settings" }, module = "options",
        usage = "(or /espi) options - open the settings",
        run = function() EspiUtils.OpenOptions() end },
    { names = { "food" }, usage = "food [on | off | status | lead <seconds> | test]", options = "food",
        run = function(action, value) EspiUtils.HandleFoodCommand(action, value) end },
    { names = { "rebuff" }, usage = "rebuff [on | off | status | lead <seconds> | test]", options = "rebuff",
        run = function(action, value) EspiUtils.HandleRebuffCommand(action, value) end },
    { names = timedWords, options = "timed",
        usage = ("<%s> [on | off | status | interval <minutes> | test]"):format(table.concat(timedWords, "|")),
        run = function(action, value, word) EspiUtils.HandleTimedReminderCommand(word, action, value) end },
    { names = { "custom" }, module = "custom", options = "timed",
        usage = "custom " .. Usage("CustomReminders") .. " - your own timed reminders",
        run = function(action, value) EspiUtils.HandleCustomReminderCommand(action, value) end },
    { names = { "move" }, usage = "move [reset] - move and resize the alert banner (shared by all characters)",
        run = HandleMove },
    { names = { "click" }, usage = "click [on | off | status] - click a Well Fed or rebuff alert to eat or cast",
        run = HandleClick },
    { names = { "sound" }, usage = "sound [on | off | next | status] - the alert sound",
        run = HandleSound },
    { names = { "snooze" }, usage = "snooze [minutes] - how long a right-click delays a timed reminder",
        run = HandleSnooze },
    { names = { "minimap" }, module = "minimap", usage = "minimap [show | hide | reset] - the minimap button",
        run = HandleMinimap },
    { names = { "bags", "bag" }, options = "bags",
        run = function(action, value) EspiUtils.HandleBagsCommand(action, value) end,
        usage = "bags [sort | bank | stop | preview | on | off | log | debug | probe | help] - help lists the group toggles" },
    { names = { "quests", "quest" }, options = "quests",
        usage = "quests " .. Usage("QuestSort") .. " - sort the quest tracker by level",
        run = function(action, value) EspiUtils.HandleQuestSortCommand(action, value) end },
    { names = { "mats", "materials" }, options = "materials",
        usage = "mats " .. Usage("Materials") .. " - raw materials of the selected recipe or the craft list",
        run = function(action, value) EspiUtils.HandleMaterialsCommand(action, value) end },
    { names = { "mouseover", "mo" }, options = "mouseover",
        run = function(action, value) EspiUtils.HandleMouseoverCommand(action, value) end,
        usage = "mouseover [add | harm | del | list | sync] <spells>" },
    { names = { "boosh", "bewsh" }, options = "bewsh",
        usage = "boosh (or bewsh) " .. Usage("Bewsh") .. " - level-up notification",
        run = function(action, value) EspiUtils.HandleBewshCommand(action, value) end },
    { names = { "thanks", "thank" }, options = "thanks",
        usage = "thanks " .. Usage("Thanks") .. " - /thank players who give you a long buff",
        run = function(action, value) EspiUtils.HandleThanksCommand(action, value) end },
    { names = { "version" }, usage = "version",
        run = function() Print("Version " .. GetVersion()) end },
}

local BY_NAME = {}
for _, command in ipairs(COMMANDS) do
    for _, name in ipairs(command.names) do BY_NAME[name] = command end
end

local function PrintHelp()
    for _, command in ipairs(COMMANDS) do Print("/espiutils " .. command.usage) end
end

-- word: the lowercased command word; rest: the text after it, with its case kept (spell links
-- and names).
local function Run(word, rest)
    local command = BY_NAME[word]
    if not command then
        PrintHelp()
        return
    end
    local action, value = rest:match("^(%S*)%s*(.*)$")
    action = action:lower()
    local openPage = command.options and (action == "options" or action == "config")
    local key = openPage and "options" or command.module or command.options
    if key and not EspiUtils.ready[key] then
        EspiUtils.PrintModuleOff(key)
        return
    end
    if openPage then
        EspiUtils.OpenOptions(command.options)
        return
    end
    command.run(action, value, word)
    EspiUtils.RefreshOptions() -- an open settings page shows what the command changed
end

SLASH_ESPIUTILS1 = "/espiutils"
SLASH_ESPIUTILS2 = "/espi"
SlashCmdList.ESPIUTILS = function(message)
    local word, rest = message:match("^%s*(%S*)%s*(.-)%s*$")
    Run(word:lower(), rest)
end

-- Short commands from the standalone addons keep working.
local function Standalone(word)
    return function(message) Run(word, strtrim(message or "")) end
end
SLASH_ESPIUTILS_BAGS1 = "/bagrules"
SLASH_ESPIUTILS_BAGS2 = "/brules"
SlashCmdList.ESPIUTILS_BAGS = Standalone("bags")
SLASH_ESPIUTILS_MO1 = "/momacro"
SLASH_ESPIUTILS_MO2 = "/mouseovermacros"
SlashCmdList.ESPIUTILS_MO = Standalone("mouseover")

-- Retail addon compartment menu (TOC: AddonCompartmentFunc*).
function EspiUtils_OnCompartmentClick()
    EspiUtils.OpenOptions()
end

-- The tooltip of every button that opens the settings (the compartment entry, the minimap
-- button). ... are extra ShowTooltip lines.
function EspiUtils.ShowSettingsTooltip(owner, ...)
    EspiUtils.ShowTooltip(owner, "ANCHOR_LEFT", "Espi Utils", { "Click to open the settings.", 0.7, 0.7, 0.7 }, ...)
end

function EspiUtils_OnCompartmentEnter(_, button)
    EspiUtils.ShowSettingsTooltip(button)
end

function EspiUtils_OnCompartmentLeave()
    GameTooltip:Hide()
end

-- Saved-data migrations ---------------------------------------------------------

-- Run in order, once per saved table: its schema field counts how many have run. Append only,
-- never reorder or remove: a save from any older version must still upgrade. Each one should
-- be safe to run twice (a hand-edited schema). Data the legacy Migrate copies in arrives on a
-- later load, so BagRules still reads its old shapes itself.
local CHARACTER_MIGRATIONS = {
    -- 1: Food's hideResting started defaulting to on; existing characters were carried over.
    function(db)
        if not db.hideRestingMigrated then db.hideResting = true end
        db.hideRestingMigrated = nil
    end,
    -- 2: the food tile position from before the shared banner.
    function(db)
        db.x, db.y = nil, nil
    end,
    -- 3: Food's settings sat at the top level, among the other modules' tables.
    function(db)
        local food = EspiUtils.SubTable(db, "food")
        for _, key in ipairs({ "enabled", "hideResting", "lead" }) do
            if food[key] == nil then food[key] = db[key] end
            db[key] = nil
        end
    end,
}

local ACCOUNT_MIGRATIONS = {
    -- 1: 1.7.0 to 1.9.x kept the banner position at tiles.banner, next to the older
    -- per-reminder tile positions, which are dropped.
    function(account)
        if type(account.banner) ~= "table" then
            local tiles = account.tiles
            account.banner = type(tiles) == "table" and type(tiles.banner) == "table" and tiles.banner or nil
        end
        account.tiles = nil
    end,
}

-- A save from a newer version (the addon was downgraded) keeps its higher schema. One that fails
-- is tried again on the next load, with the ones after it.
local function RunMigrations(db, migrations)
    local done = EspiUtils.IsWholeInRange(db.schema, 0, math.huge) and db.schema or 0
    if done >= #migrations then return end
    for i = done + 1, #migrations do
        if not EspiUtils.SafeCall(migrations[i], db) then return end
        db.schema = i
    end
end

-- Loading ---------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, _, name)
    if name ~= addonName then return end
    self:UnregisterEvent("ADDON_LOADED")
    EspiUtilsDB = EspiUtilsDB or {}
    EspiUtilsAccountDB = EspiUtilsAccountDB or {}
    local settings, account = EspiUtilsDB, EspiUtilsAccountDB
    -- Module inits can assume the current shape.
    RunMigrations(settings, CHARACTER_MIGRATIONS)
    RunMigrations(account, ACCOUNT_MIGRATIONS)

    EspiUtils.SafeCall(EspiUtils.InitGeneral, EspiUtils.SubTable(account, "general"))
    EspiUtils.SafeCall(EspiUtils.Banner.Init, account)
    local stores = { settings = settings, account = account }
    for _, module in ipairs(MODULES) do InitModule(module, stores) end
end)
