-- Boosh (code name Bewsh): a level-up notification. Everyone says "ding"; this says you booshed.
-- Players only see "boosh"; identifiers, the banner key and the saved account.bewsh table keep the old name.

local addonName, EspiUtils = ...

local Print = EspiUtils.Printer("Boosh", "ffd100")

local ICON = "Interface\\Icons\\Spell_Holy_SurgeOfLight"
local DISPLAY_SECONDS = 6
local GUILD_ALERT_SECONDS = 20
local BLOCK_WINDOW = 2 -- seconds after a guild send in which a blocked action is taken to be that send
local DEFAULTS = { enabled = true, guild = false, party = false }
local STORY = "Everyone says \"ding\" when they level, a habit from the EverQuest days. "
    .. "Back in vanilla WoW, Espi joked that it's really more of a \"boosh\" noise, and it stuck."

local settings = {} -- EspiUtils.InitializeBewsh replaces it with the saved table
local pendingChat = {}
local guildSend -- the last guild send, until it is known to be blocked: { message, at, story }

local events = CreateFrame("Frame")

-- Forgets a blocked guild post and takes back the alert that offers it.
local function DropGuildOffer()
    guildSend = nil
    EspiUtils.Banner.Dismiss("bewshguild")
end

local function Dismiss()
    EspiUtils.Banner.Dismiss("bewsh")
    DropGuildOffer()
end

-- preview: ignore the hide options (the Preview button and /espiutils boosh test); returns
-- false when the preview is blocked.
local function Show(level, preview)
    local alert = {
        key = "bewsh",
        title = "Boosh!",
        text = level and ("You booshed! Level %d."):format(level) or "You booshed!",
        icon = ICON,
        duration = DISPLAY_SECONDS,
        tooltip = { "Why boosh?", STORY },
    }
    if preview then return EspiUtils.Banner.Preview(alert) end
    EspiUtils.Banner.Push(alert)
end

-- Chat ------------------------------------------------------------------------

local function ChatLocked()
    return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()
end

local sendChatMessage = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage

-- Returns true if the message went out.
local function Send(message, channel)
    if pcall(sendChatMessage, message, channel) then return true end
    Print("couldn't post to " .. channel:lower() .. ".")
    return false
end

-- Opens the chat box with message ready for guild chat; the player's Enter sends it.
local function OpenGuildChat(message)
    local open = ChatFrameUtil and ChatFrameUtil.OpenChat or ChatFrame_OpenChat
    if not (open and pcall(open, "/g " .. message)) then
        Print("the game blocked the guild post. To post it yourself, type: /g " .. message)
    end
end

-- WoW Forever blocks addons from posting to guild chat while it is linked to Discord. The send
-- raises no error, only ADDON_ACTION_BLOCKED, so remember what was sent until that can arrive.
local function ExpectGuildSend(message, story)
    guildSend = { message = message, at = GetTime(), story = story }
end

local function OnBlocked()
    local blocked = guildSend
    guildSend = nil
    if not blocked or GetTime() - blocked.at > BLOCK_WINDOW then return end
    -- The player just clicked or typed for the story. A level up can come at any moment, and
    -- opening the chat box then would take the keyboard, so that one waits for a click.
    -- Next frame: a typed command's Enter is still closing the chat box until then.
    if blocked.story then
        C_Timer.After(0, function() OpenGuildChat(blocked.message) end)
        return
    end
    EspiUtils.Banner.Push({
        key = "bewshguild",
        title = "Boosh your guild?",
        text = "Click here, then press Enter to post it.",
        icon = ICON,
        duration = GUILD_ALERT_SECONDS,
        hold = true, -- a long fight must not lose the post
        tooltip = { "Why the extra step?", "The game doesn't let addons post to guild chat while it is linked to Discord." },
        onLeftClick = function() OpenGuildChat(blocked.message) end,
    })
end

local function GroupChannel()
    local home = LE_PARTY_CATEGORY_HOME or 1
    if IsInGroup(home) then
        return IsInRaid(home) and "RAID" or "PARTY"
    end
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    end
end

-- Channels the player opted into and can post in right now.
local function Channels()
    local list = {}
    if settings.guild and IsInGuild() then
        list[#list + 1] = "GUILD"
    end
    local group = settings.party and GroupChannel()
    if group then
        list[#list + 1] = group
    end
    return list
end

local function ClearPendingChat()
    pendingChat = {}
    events:UnregisterEvent("PLAYER_REGEN_ENABLED")
end

local function PostLevel(message, channel)
    if channel == "GUILD" then ExpectGuildSend(message) end
    Send(message, channel)
end

local function PostChat(message)
    local channels = Channels()
    if #channels == 0 then return end
    if ChatLocked() then
        pendingChat[#pendingChat + 1] = { message = message, channels = channels }
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    for _, channel in ipairs(channels) do
        PostLevel(message, channel)
    end
end

local function FlushChat()
    local queued = pendingChat
    ClearPendingChat()
    if #queued == 0 then return end
    if ChatLocked() then
        Print("chat was locked, so deferred Boosh messages weren't sent.")
        return
    end
    -- Only post to channels still open now (e.g. skip a party you left mid-combat).
    local eligible = {}
    for _, channel in ipairs(Channels()) do eligible[channel] = true end
    for _, entry in ipairs(queued) do
        for _, channel in ipairs(entry.channels) do
            if eligible[channel] then PostLevel(entry.message, channel) end
        end
    end
end

-- Events ----------------------------------------------------------------------

events:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_LEVEL_UP" then
        if not settings.enabled then return end
        Show(arg1)
        PostChat(("boosh (%d)"):format(arg1 or UnitLevel("player") + 1))
    elseif event == "PLAYER_REGEN_ENABLED" then
        FlushChat()
    elseif event == "ADDON_ACTION_BLOCKED" and arg1 == addonName then
        OnBlocked()
    end
end)

-- store: EspiUtilsAccountDB.bewsh. Anything that is not a boolean falls back to its default.
function EspiUtils.InitializeBewsh(store)
    settings = store
    EspiUtils.ApplyDefaults(settings, DEFAULTS)
    EspiUtils.RegisterEvents(events, { "PLAYER_LEVEL_UP", "ADDON_ACTION_BLOCKED" })
end

-- API shared by the slash command and the options screen.
EspiUtils.Bewsh = {
    Story = STORY,
    GetSettings = function() return settings end,
    Set = function(key, on)
        if DEFAULTS[key] == nil then return end
        settings[key] = on and true or false
        if key == "enabled" and not on then
            ClearPendingChat()
            Dismiss()
        elseif key == "guild" and not on then
            DropGuildOffer()
        end
    end,
    -- Shows the alert for a few seconds; false when in combat or dead.
    Preview = function()
        return Show(UnitLevel("player"), true)
    end,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(settings, DEFAULTS, { overwrite = true })
        ClearPendingChat()
        Dismiss()
    end,
}

local OnOff = EspiUtils.OnOff

-- Story targets: each returns the chat channel, or nil plus why it can't post there.
local STORY_TARGETS = {
    say = function() return "SAY" end,
    party = function() return GroupChannel(), "you're not in a group." end,
    guild = function() return IsInGuild() and "GUILD" or nil, "you're not in a guild." end,
}
local STORY_USAGE = "story [say | party | guild]"
local USAGE = "[on | off | status | guild | party | test | " .. STORY_USAGE .. "]"
EspiUtils.Bewsh.Usage = USAGE

-- Prints the story, or posts it to say (one message) or party/guild (one sentence per message).
local function TellStory(target)
    if target == "" then
        Print(STORY)
        return
    end
    local resolve = STORY_TARGETS[target]
    if not resolve then
        Print("use /espiutils boosh " .. STORY_USAGE .. ".")
        return
    end
    local channel, reason = resolve()
    if not channel then
        Print(reason)
        return
    end
    if ChatLocked() then
        Print("chat is locked right now, try again later.")
        return
    end
    -- Outside instances, SAY allows one message per keypress, so it gets the whole story at once.
    if channel == "SAY" then
        Send(STORY, channel)
        return
    end
    if channel == "GUILD" then ExpectGuildSend(STORY, true) end
    -- Every sentence in STORY must end in . ! or ?, or this pattern drops it.
    for sentence in STORY:gmatch("%S.-[%.!?]") do
        if not Send(sentence, channel) then return end
    end
end

EspiUtils.Bewsh.TellStory = TellStory

function EspiUtils.HandleBewshCommand(action, value)
    local api = EspiUtils.Bewsh
    if action == "on" or action == "off" then
        api.Set("enabled", action == "on")
        Print("level-up notification " .. OnOff(settings.enabled) .. ".")
    elseif action == "guild" or action == "party" then
        api.Set(action, not settings[action])
        Print(("posting \"boosh\" to %s %s."):format(action, OnOff(settings[action])))
    elseif action == "test" then
        if not api.Preview() then EspiUtils.PrintPreviewBlocked() end
    elseif action == "story" then
        TellStory(value:lower())
    elseif action == "" or action == "status" then
        Print(("level-up notification %s. Guild post %s, party post %s."):format(
            OnOff(settings.enabled), OnOff(settings.guild), OnOff(settings.party)))
    else
        Print("use /espiutils boosh " .. USAGE .. ".")
    end
end
