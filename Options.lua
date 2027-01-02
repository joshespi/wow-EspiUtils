local _, EspiUtils = ...

-- Options screen: a main page plus one subpage per feature, in the game's
-- Settings window (Esc > Options > AddOns). Built from plain frames so it
-- works on both the retail and WoW Forever clients.
-- OptionsKit.lua has the page and control builders. The Bag Rules and Mouseover Macros pages
-- are in OptionsBags.lua and OptionsMouseover.lua.

local DISCORD_URL = "https://discord.gg/6QXzmaSjW"
local GITHUB_ISSUES_URL = "https://github.com/joshespi/EspiUtils/issues"
local GITHUB_SPONSORS_URL = "https://github.com/sponsors/joshespi"
local VENMO_URL = "https://venmo.com/u/Josh-Espinoza-18"
local BTC_ADDRESS = "bc1q3742790fs0xe93nlcj3e4ta5m0fenykkt5euqq"
-- Empty if OptionsKit.lua failed to load, so this file still loads: InitializeOptions then
-- fails, which turns only the settings window off.
local Kit = EspiUtils.OptionsKit or {}
local RefreshPanel = Kit.RefreshPanel
local NewContent = Kit.NewContent
local AddNote = Kit.AddNote
local AddHeader = Kit.AddHeader
local AddCheck = Kit.AddCheck
local AddSettingCheck = Kit.AddSettingCheck
local AddChecks = Kit.AddChecks
local AddFeatureRow = Kit.AddFeatureRow
local AddNumber = Kit.AddNumber
local AddButtons = Kit.AddButtons
local AddCopyBox = Kit.AddCopyBox
local AddDefaults = Kit.AddDefaults
local PreviewButton = Kit.PreviewButton
local PlaceEditBox = Kit.PlaceEditBox
local Tooltip = Kit.Tooltip
local pages = {}   -- key -> panel
local ordered = {}

-- Builds the page's controls with build(panel), once; then fills them.
local function ShowPage(page)
    if not page.built then
        page.built = true -- set first: a build error must not add a second set of controls
        page.build(NewContent(page, page.name))
    end
    RefreshPanel(page)
end

-- Registers an empty page; its controls are built when it is first shown, since most
-- sessions never open Settings. Every key but "main" is a subpage under the main page.
local function NewPage(key, title, build)
    local page = CreateFrame("Frame")
    page.name = title
    page.refreshers = {}
    page.build = build
    -- The Settings window can show a page without firing OnShow the first time,
    -- so also use its own refresh hook.
    page:SetScript("OnShow", ShowPage)
    page.OnRefresh = ShowPage
    -- The Settings window can reset a page that was never shown: build it, then run the
    -- reset AddDefaults set (pages without one have nothing to reset).
    page.OnDefault = function()
        ShowPage(page)
        if page.reset then page.reset() end
    end
    pages[key] = page
    if key ~= "main" then
        ordered[#ordered + 1] = page
    end
    return page
end

-- Pages ----------------------------------------------------------------------

-- Runs build(panel), which can assume the module is ready. While it is off, only says why.
local function BuildIfReady(panel, key, build)
    if EspiUtils.ready[key] then return build(panel) end
    AddNote(panel, "|cffff6060Off:|r " .. EspiUtils.ModuleOffText(key))
end

local function BuildMinimap(panel)
    local minimap = EspiUtils.MinimapButton
    AddCheck(panel, "Show minimap button", "Click it to open these settings. Drag it to move it around the minimap.",
        function() return not minimap.GetSettings().hide end, minimap.SetShown)
    AddButtons(panel, {
        { label = "Reset position", width = 120, onClick = minimap.ResetPosition },
    })
end

local MOVE_BUTTON = {
    label = "Move banner",
    tip = "Show the alert banner to drag and resize (scroll over it). Right-click it to lock. The position is shared by all characters.",
    onClick = function()
        -- The Settings window would cover the reminders, so close it to drag.
        if EspiUtils.Banner.ToggleMove() and SettingsPanel and SettingsPanel:IsShown() then
            HideUIPanel(SettingsPanel)
        end
    end,
}

-- One of the built-in timed reminders, for the overview. Named here, not from Timed.List(),
-- since the row is shown even when that module is off.
local function TimedFeature(command, name, about)
    return { key = "timed", name = name, about = about,
        get = function() return EspiUtils.Timed.Get(command).enabled end,
        set = function(on) EspiUtils.Timed.SetEnabled(command, on) end }
end

-- The main page's on/off rows. key: the module's, and its page's unless page says otherwise.
-- get and set go through the module, so nothing here runs while it is off.
local FEATURES = {
    { key = "food", name = "Food Reminder", about = "Well Fed is missing or running out",
        get = function() return EspiUtils.Food.GetSettings().enabled end,
        set = function(on) EspiUtils.Food.SetEnabled(on) end },
    { key = "rebuff", name = "Class Rebuff", about = "Your class buff is missing or running out",
        get = function() return EspiUtils.Rebuff.GetSettings().enabled end,
        set = function(on) EspiUtils.Rebuff.SetEnabled(on) end,
        -- As on its page: no switch for a class without tracked buffs.
        unused = function()
            if not EspiUtils.Rebuff.HasBuffs() then return "No buffs are tracked for this class" end
        end },
    TimedFeature("posture", "Posture", "Periodic reminder to sit up straight"),
    TimedFeature("water", "Water", "Periodic reminder to drink water"),
    TimedFeature("standup", "Stand up", "Periodic reminder to stand up"),
    { key = "custom", page = "timed", name = "Custom reminders", about = "Your own, each with its own switch" },
    { key = "bags", name = "Bag Rules", about = "Clean Up button sorts by your groups",
        get = function() return EspiUtils.Bags.GetSettings().enabled end,
        set = function(on) EspiUtils.Bags.Set("enabled", on) end },
    { key = "quests", name = "Quest Tracker", about = "Sorts tracked quests by level",
        get = function() return EspiUtils.QuestSort.GetSettings().enabled end,
        set = function(on) EspiUtils.QuestSort.SetEnabled(on) end },
    { key = "materials", name = "Raw Materials", about = "Breaks recipes down to raw materials",
        get = function() return EspiUtils.Materials.GetSettings().enabled end,
        set = function(on) EspiUtils.Materials.SetEnabled(on) end },
    { key = "mouseover", name = "Mouseover Macros", about = "Makes mouseover macros for your spells" },
    { key = "bewsh", name = "Boosh", about = "Alert when you level up",
        get = function() return EspiUtils.Bewsh.GetSettings().enabled end,
        set = function(on) EspiUtils.Bewsh.Set("enabled", on) end },
    { key = "thanks", name = "Buff Thanks", about = "Does /thank at players who buff you",
        get = function() return EspiUtils.Thanks.GetSettings().enabled end,
        set = function(on) EspiUtils.Thanks.SetEnabled(on) end },
}

local function AddFeatures(panel)
    for _, feature in ipairs(FEATURES) do
        local ready = EspiUtils.ready[feature.key]
        local unused = ready and feature.unused and feature.unused()
        AddFeatureRow(panel, {
            name = feature.name,
            about = unused or feature.about,
            offText = not ready and EspiUtils.ModuleOffText(feature.key) or nil,
            get = not unused and feature.get or nil,
            set = feature.set and function(on)
                feature.set(on)
                EspiUtils.RefreshOptions()
            end,
            open = function() EspiUtils.OpenOptions(feature.page or feature.key) end,
        })
    end
end

local function BuildMain(panel)
    AddNote(panel, "Small quality-of-life tools. Turn features on or off here, or press Open for their settings. Everything is also available from chat: /espiutils with no arguments lists the commands.")
    AddHeader(panel, "Features")
    AddFeatures(panel)
    AddHeader(panel, "All reminders")
    local general = EspiUtils.General
    AddChecks(panel, general.GetSettings, general.Set, {
        { "sound", "Play a sound when a reminder appears", "Off by default." },
        { "hideMounted", "Hide while mounted", "Reminders return when you dismount." },
        { "hidePvP", "Hide in battlegrounds and arenas", nil },
        { "timedHideInstances", "Hide posture, water, stand up and custom reminders in instances", "Well Fed and rebuff reminders are not affected." },
        { "clickFix", "Click an alert to fix it", "Left-click a Well Fed alert to eat the food it found, or a rebuff alert to cast the buff on the player it names. Out of combat only. While on, these alerts catch mouse clicks; turn it off to click through them." },
    })
    AddButtons(panel, {
        { label = function() return "Sound: " .. general.SoundLabel() end, width = 190, tip = "Click to step through the alert sounds. Each one plays as you pick it.",
          onClick = general.NextSound },
        { label = "Test sound", width = 110, onClick = general.PlaySound },
    })
    AddButtons(panel, {
        PreviewButton(EspiUtils.Banner.Test, "Test banner", 110,
            "Queue three sample alerts to see them appear one after another."),
        MOVE_BUTTON,
        { label = "Reset all", width = 110,
          tip = "Default settings for these options and the snooze length, and the default banner position and size.",
          onClick = function()
              general.Reset()
              EspiUtils.Banner.ResetPosition()
              EspiUtils.RefreshOptions()
          end },
    })
    AddHeader(panel, "Minimap button")
    BuildIfReady(panel, "minimap", BuildMinimap)
    AddHeader(panel, "Feature requests and bug reports")
    AddNote(panel, "Join the Discord (click the box, Ctrl+C to copy, paste into your browser):")
    AddCopyBox(panel, DISCORD_URL, 300)
    AddNote(panel, "Or report bugs on GitHub:")
    AddCopyBox(panel, GITHUB_ISSUES_URL, 380)
    AddHeader(panel, "Support the addon")
    AddNote(panel, "Optional. Venmo (click the box, Ctrl+C to copy, paste into your browser):")
    AddCopyBox(panel, VENMO_URL, 300)
    AddNote(panel, "GitHub Sponsors:")
    AddCopyBox(panel, GITHUB_SPONSORS_URL, 300)
    AddNote(panel, "Bitcoin (BTC) address:")
    AddCopyBox(panel, BTC_ADDRESS, 380)
end

-- The banner's position is set on the main page.
local function AddReminderActions(panel, api)
    AddButtons(panel, { PreviewButton(api.Preview) })
    AddDefaults(panel, api.ResetDefaults)
end

-- Shared page body for the Food and Rebuff reminders.
local function AddBuffControls(panel, api, enableLabel)
    AddSettingCheck(panel, enableLabel, nil, api, "enabled", api.SetEnabled)
    AddSettingCheck(panel, "Hide in rested areas", "Hide the reminder in cities and inns.",
        api, "hideResting", api.SetHideResting)
    AddNumber(panel, "Expiry warning (seconds, 0 = missing only)",
        0, api.MAX_LEAD,
        function() return api.GetSettings().lead end,
        api.SetLead)
    AddReminderActions(panel, api)
end

local function BuildFood(panel)
    AddNote(panel, "Shows a reminder when the Well Fed buff is missing or about to run out. Waits while swimming or on a flight path.")
    AddBuffControls(panel, EspiUtils.Food, "Enable food reminder")
end

local function BuildRebuff(panel)
    AddNote(panel, "Reminds you to recast your class buffs (Fortitude, Arcane Intellect, Mark of the Wild, Battle Shout, armors) when they are missing or about to run out. Paladins are warned when a blessing they cast is running low.")
    local rebuff = EspiUtils.Rebuff
    if not rebuff.HasBuffs() then
        AddNote(panel, "No buffs are tracked for this character's class.")
        return
    end
    AddBuffControls(panel, rebuff, "Enable rebuff reminder")
end

local function BuildTimed(panel)
    AddNote(panel, "Periodic reminders that appear for a few seconds. They wait until you are alive and out of combat. Right-click one to snooze it.")
    local general = EspiUtils.General
    AddNumber(panel, "Snooze on right-click (minutes)", 1, general.MAX_SNOOZE, general.GetSnooze, general.SetSnooze)
    for _, definition in ipairs(EspiUtils.Timed.List()) do
        local command = definition.command
        AddHeader(panel, definition.title)
        AddCheck(panel, "Enabled", nil,
            function() return EspiUtils.Timed.Get(command).enabled end,
            function(on) EspiUtils.Timed.SetEnabled(command, on) end)
        AddNumber(panel, "Interval (minutes)",
            1, EspiUtils.Timed.MAX_MINUTES,
            function() return EspiUtils.Timed.Get(command).minutes end,
            function(v) return EspiUtils.Timed.SetMinutes(command, v) end)
        AddButtons(panel, {
            PreviewButton(function() return EspiUtils.Timed.Test(command) end),
        })
    end
    AddDefaults(panel, EspiUtils.Timed.Reset)
    AddNote(panel, "Resets the snooze and the three reminders above. Your custom reminders are kept.")
end

-- One line of the custom reminders: title, text, minutes, enabled, Preview, Clear. id is the row
-- number and the entry's id. Boxes save when they lose the focus.
local function AddCustomRow(panel, id)
    local custom = EspiUtils.CustomReminders
    local y = panel.y
    local boxes, check = {}, nil

    -- get() is the box's saved text; save(typed) stores it. limit: in characters, a "|" being one.
    local function AddBox(x, width, limit, tip, get, save)
        local box = PlaceEditBox(panel, width, x, y)
        local filled -- the box's text while the player hasn't changed it
        function box.Fill()
            local text = custom.Escape(get())
            box:SetMaxLetters(limit + #text - #get()) -- an escaped "|" takes two
            box:SetText(text)
            box:SetCursorPosition(0)
            filled = box:GetText()
        end
        function box.Commit()
            local typed = box:GetText()
            if typed == filled then return end
            save(custom.Unescape(typed))
            box.Fill()
        end
        box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        box:SetScript("OnEscapePressed", function(self) self.Fill() self:ClearFocus() end)
        Tooltip(box, tip)
        boxes[#boxes + 1] = box
        return box
    end

    local function Entry() return custom.Get(id) end
    -- A box being typed in keeps its text.
    local function Refresh()
        for _, box in ipairs(boxes) do
            if not box:HasFocus() then box.Fill() end
        end
        local entry = Entry()
        check:SetChecked(entry and entry.title ~= "" and entry.enabled or false)
    end
    -- Buttons don't take the focus from a box, so they save what is typed first.
    local function Commit()
        for _, box in ipairs(boxes) do box.Commit() end
        Refresh()
    end

    local number = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    number:SetPoint("TOPLEFT", 16, y - 4)
    number:SetText(id .. ".")
    AddBox(38, 125, custom.MAX_TITLE, ("Title, up to %d characters. Empty: the reminder doesn't run."):format(custom.MAX_TITLE),
        function() return Entry() and Entry().title or "" end,
        function(typed) custom.SetTitle(id, typed) end)
    AddBox(175, 180, custom.MAX_TEXT, ("Text under the title, up to %d characters. Optional."):format(custom.MAX_TEXT),
        function() return Entry() and Entry().text or "" end,
        function(typed) custom.SetText(id, typed) end)
    local range = ("Whole number from %d to %d."):format(1, custom.MAX_MINUTES)
    AddBox(367, 36, 4, "Minutes between reminders. " .. range,
        function() return tostring(Entry() and Entry().minutes or custom.DEFAULT_MINUTES) end,
        function(typed)
            local minutes = tonumber(typed)
            if minutes and not custom.SetMinutes(id, minutes) then
                EspiUtils.Print("Minutes: " .. range)
            end
        end):SetNumeric(true)
    for _, box in ipairs(boxes) do box:SetScript("OnEditFocusLost", Commit) end

    check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", 408, y + 5)
    check:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        Commit()
        custom.SetEnabled(id, on)
        Refresh()
    end)
    Tooltip(check, "Enabled. Needs a title.")

    local preview = EspiUtils.NewButton(panel, 66, 22, "Preview")
    preview:SetPoint("TOPLEFT", 444, y)
    preview:SetScript("OnClick", function()
        Commit()
        local entry = Entry()
        if not entry or entry.title == "" then
            EspiUtils.Print(("Custom reminder %d needs a title first."):format(id))
        elseif not custom.Test(id) then
            EspiUtils.PrintPreviewBlocked()
        end
    end)
    local clear = EspiUtils.NewButton(panel, 54, 22, "Clear")
    clear:SetPoint("TOPLEFT", 514, y)
    clear:SetScript("OnClick", function()
        for _, box in ipairs(boxes) do box:ClearFocus() end
        custom.Clear(id)
        Refresh()
    end)
    Tooltip(clear, "Delete this reminder.")

    panel.refreshers[#panel.refreshers + 1] = Refresh
    panel.y = y - 30
end

local function BuildCustom(panel)
    AddNote(panel, "Your own reminders, shared by all your characters. They follow the same rules as the ones above, snooze included. A row without a title is saved but doesn't run.")
    for _, column in ipairs({ { 38, "Title" }, { 175, "Text" }, { 367, "Minutes" }, { 416, "On" } }) do
        local heading = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        heading:SetPoint("TOPLEFT", column[1], panel.y)
        heading:SetText(column[2])
    end
    panel.y = panel.y - 18
    for id = 1, EspiUtils.CustomReminders.MAX do AddCustomRow(panel, id) end
end

-- Two modules on one page: either can be off without hiding the other.
local function BuildTimedPage(panel)
    BuildIfReady(panel, "timed", BuildTimed)
    AddHeader(panel, "Custom reminders")
    BuildIfReady(panel, "custom", BuildCustom)
end

local function BuildQuests(panel)
    AddNote(panel, "Sorts the quest tracker by quest level, lowest at the top unless you tick \"Highest level at the top\". Off leaves the tracker in the game's order.")
    local qs = EspiUtils.QuestSort
    AddSettingCheck(panel, "Sort tracked quests by level", nil, qs, "enabled", qs.SetEnabled)
    AddCheck(panel, "Highest level at the top", "Unticked, the lowest level quest is at the top.",
        function() return qs.GetSettings().order == "desc" end,
        function(on) qs.SetOrder(on and "desc" or "asc") end)
    AddNote(panel, "Sort now tracks every quest in your log except dungeon and raid quests that aren't grey, sorted once even with sorting off. Only green quests tracks your green and grey quests, or the five lowest-level ones if none qualify. Both are on the tracker's Sort button.")
    AddButtons(panel, {
        { label = "Sort now", width = 100, onClick = qs.SortOnce,
          tip = "Tracks every quest in your log except dungeon and raid quests that aren't grey." },
        { label = "Only green quests", width = 180, onClick = qs.KeepEasy,
          tip = "Tracks only your green and grey quests." },
    })
    AddDefaults(panel, qs.ResetDefaults)
end

local function BuildMaterials(panel)
    AddNote(panel, "Adds a panel beside the professions window that breaks the selected recipe down to raw materials for the number in the Create box. Recipes are learned as you open each profession.")
    local mats = EspiUtils.Materials
    AddSettingCheck(panel, "Enable raw materials", nil, mats, "enabled", mats.SetEnabled)
    AddChecks(panel, mats.GetSettings, mats.Set, {
        { "showPanel", "Show the panel", "Also toggled by the Mats button on the professions window." },
        { "countBank", "Count bank and reagent bank", "Unticked, only your bags count as owned." },
        { "useIntermediates", "Use intermediates I already have", "Owned intermediates (bolts, powder) reduce the raw totals and show as their own rows." },
        { "expandOthers", "Expand other professions' recipes", "Break down reagents crafted by another profession once you've opened it." },
        { "tooltip", "Show craft list needs in item tooltips", "Adds a line such as \"Craft list: need 12, have 5\" to materials on your craft list." },
    })
    AddNote(panel, "/espiutils mats [count] prints the breakdown to chat; mats add [count], list and clear manage the craft list; mats copy opens what you're short of as text to copy.")
    AddDefaults(panel, mats.ResetDefaults)
end

local function BuildBewsh(panel)
    local bewsh = EspiUtils.Bewsh
    AddNote(panel, "Shows \"You booshed!\" when you level up. Hover over it for the story.")
    AddNote(panel, "|cffffd100Why boosh?|r " .. bewsh.Story)
    -- Chat posts only happen with the alert enabled.
    local whenEnabled = { enabledIf = function() return bewsh.GetSettings().enabled end }
    AddChecks(panel, bewsh.GetSettings, function(key, on)
        bewsh.Set(key, on)
        if key == "enabled" then RefreshPanel(panel) end
    end, {
        { "enabled", "Enable Boosh on level up", "Turns on the alert and any chat posts you select below." },
        { "guild", "On level up: post \"boosh\" to guild", "Sends \"boosh (<level>)\" to guild chat instead of you typing ding.", whenEnabled },
        { "party", "On level up: post \"boosh\" to group chat", "Sends \"boosh (<level>)\" to your party or raid, or to instance chat if you only have a matchmaking group. If chat is locked, it is sent after combat.", whenEnabled },
    })
    AddReminderActions(panel, bewsh)
    AddHeader(panel, "Tell the story now")
    local storyButtons = {}
    for _, story in ipairs({
        { "say", "say chat as one message" },
        { "party", "your party, raid or instance chat, one sentence per message" },
        { "guild", "guild chat, one sentence per message" },
    }) do
        local target = story[1]
        storyButtons[#storyButtons + 1] = {
            label = "Story to " .. target, width = 110,
            tip = "Posts the Why boosh story to " .. story[2] .. ".",
            onClick = function() bewsh.TellStory(target) end,
        }
    end
    AddButtons(panel, storyButtons)
end

local function BuildThanks(panel)
    local thanks = EspiUtils.Thanks
    AddNote(panel, "Your character does /thank at a stranger or party member who gives you a new buff of 5 minutes or longer. Each player is thanked at most once every 5 minutes.")
    AddSettingCheck(panel, "Thank players who buff you", "Off by default. Other players see the emote.",
        thanks, "enabled", thanks.SetEnabled)
    AddNote(panel, "Strangers are only thanked while they are your target, mouseover or focus, or their nameplate shows. Raid members are never thanked. It stays quiet for buffs gained in combat or right after a loading screen, for refreshed buffs, and while you are dead, AFK, stealthed or on a flight path.")
    AddNote(panel, "If another addon also thanks players for buffs, turn one of them off, or they are thanked twice.")
    AddDefaults(panel, thanks.ResetDefaults)
end

-- Registration ---------------------------------------------------------------

local function Register(main)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        local ok, err = pcall(function()
            local category = Settings.RegisterCanvasLayoutCategory(main, main.name)
            main.category = category
            for _, panel in ipairs(ordered) do
                panel.category = Settings.RegisterCanvasLayoutSubcategory(category, panel, panel.name)
            end
            Settings.RegisterAddOnCategory(category)
        end)
        if ok then return end
        EspiUtils.Print("Couldn't register the settings panel: " .. tostring(err))
    end
    if InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(main)
        for _, panel in ipairs(ordered) do
            panel.parent = main.name
            InterfaceOptions_AddCategory(panel)
        end
    end
end

-- A module's settings page.
local function NewModulePage(key, title, build)
    NewPage(key, title, function(panel) BuildIfReady(panel, key, build) end)
end

function EspiUtils.InitializeOptions()
    assert(EspiUtils.OptionsKit, "OptionsKit.lua didn't load")
    NewModulePage("food", "Food Reminder", BuildFood)
    NewModulePage("rebuff", "Class Rebuff", BuildRebuff)
    NewPage("timed", "Timed Reminders", BuildTimedPage)
    NewModulePage("bags", "Bag Rules", EspiUtils.BuildBagsPage)
    NewModulePage("quests", "Quest Tracker", BuildQuests)
    NewModulePage("materials", "Raw Materials", BuildMaterials)
    NewModulePage("mouseover", "Mouseover Macros", EspiUtils.BuildMouseoverPage)
    NewModulePage("bewsh", "Boosh (Level Up)", BuildBewsh)
    NewModulePage("thanks", "Buff Thanks", BuildThanks)
    Register(NewPage("main", "Espi Utils", BuildMain))
end

-- Re-reads every built page's controls after settings changed from outside the page.
-- Unbuilt pages fill themselves when first shown.
function EspiUtils.RefreshOptions()
    for _, page in pairs(pages) do
        if page.built then RefreshPanel(page) end
    end
end

-- key: a page key from InitializeOptions; nil or unknown opens the main page.
function EspiUtils.OpenOptions(key)
    -- The minimap button and the addon compartment call this without a check of their own.
    if not EspiUtils.ready.options then
        EspiUtils.PrintModuleOff("options")
        return
    end
    local panel = pages[key] or pages.main
    if InCombatLockdown() then
        EspiUtils.Print("Settings can't be opened in combat.")
        return
    end
    local target = panel.category or pages.main.category
    if target and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(target:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        -- Known quirk: the first call can land on the wrong page.
        InterfaceOptionsFrame_OpenToCategory(panel)
        InterfaceOptionsFrame_OpenToCategory(panel)
    else
        EspiUtils.Print("No settings window on this client; use /espiutils for the commands.")
    end
end
