-- Unit specs for the alert, chat posting and command words in Bewsh.lua, run with:
-- busted spec/bewsh_spec.lua

local helpers = require("helpers")

local SENTENCE1 = "Everyone says \"ding\" when they level, a habit from the EverQuest days."
local SENTENCE2 = "Back in vanilla WoW, Espi joked that it's really more of a \"boosh\" noise, and it stuck."

describe("Bewsh chat", function()
    local restore, addon, boosh, events
    -- Game state the stubs read; tests change it.
    local sent, locked, guild, home, raid, instance, failOn
    -- Banner calls, and whether it allows a preview.
    local pushed, previewed, previewable
    -- The clock, and the text the chat box was opened with.
    local now, opened
    -- Banner keys dismissed, and functions waiting for the next frame.
    local dismissed, nextFrame
    -- Runs inside each send, when set.
    local onSend

    local function Fire(...) events.Fire(...) end

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "C_ChatInfo", "SendChatMessage", "IsInGroup",
            "IsInRaid", "IsInGuild", "UnitLevel", "LE_PARTY_CATEGORY_HOME", "LE_PARTY_CATEGORY_INSTANCE",
            "GetTime", "ChatFrameUtil", "ChatFrame_OpenChat", "C_Timer" })
        events, sent = helpers.FakeEvents(), {}
        locked, guild, home, raid, instance, failOn = false, true, true, false, false, nil
        _G.CreateFrame = events.CreateFrame
        _G.LE_PARTY_CATEGORY_HOME, _G.LE_PARTY_CATEGORY_INSTANCE = 1, 2
        _G.C_ChatInfo = {
            InChatMessagingLockdown = function() return locked end,
            SendChatMessage = function(message, channel)
                if channel == failOn then error("blocked") end
                sent[#sent + 1] = channel .. ": " .. message
                if onSend then onSend() end
            end,
        }
        _G.IsInGroup = function(category)
            if category == 2 then return instance end
            return home
        end
        _G.IsInRaid = function() return raid end
        _G.IsInGuild = function() return guild end
        _G.UnitLevel = function() return 41 end
        now, opened, dismissed, nextFrame, onSend = 100, {}, {}, {}, nil
        _G.C_Timer = { After = function(_, fn) nextFrame[#nextFrame + 1] = fn end }
        _G.GetTime = function() return now end
        _G.ChatFrameUtil = { OpenChat = function(text) opened[#opened + 1] = text end }
        _G.ChatFrame_OpenChat = nil
        pushed, previewed, previewable = {}, {}, true
        addon = helpers.FakeAddon({ Banner = {
            Push = function(alert) pushed[#pushed + 1] = alert end,
            Preview = function(alert)
                previewed[#previewed + 1] = alert
                return previewable
            end,
            Dismiss = function(key) dismissed[key] = true end,
        } })
        assert(loadfile("Bewsh.lua"))("EspiUtils", addon)
        boosh = addon.Bewsh
    end)
    after_each(function() restore() end)

    local function Start(toGuild, toParty)
        addon.InitializeBewsh({ guild = toGuild, party = toParty })
    end

    describe("on level up", function()
        it("posts nothing with both options off", function()
            Start(false, false)
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({}, sent)
        end)

        it("queues nothing with both options off and chat locked", function()
            Start(false, false)
            locked = true
            Fire("PLAYER_LEVEL_UP", 42)
            locked = false
            boosh.Set("guild", true)
            Fire("PLAYER_REGEN_ENABLED")
            assert.same({}, sent)
        end)

        it("posts nothing while turned off", function()
            Start(true, true)
            boosh.Set("enabled", false)
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({}, sent)
        end)

        it("posts to guild and party", function()
            Start(true, true)
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({ "GUILD: boosh (42)", "PARTY: boosh (42)" }, sent)
        end)

        it("skips the guild and the group when in neither", function()
            Start(true, true)
            guild, home = false, false
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({}, sent)
        end)

        it("uses raid chat in a raid", function()
            Start(false, true)
            raid = true
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({ "RAID: boosh (42)" }, sent)
        end)

        it("uses instance chat in an instance-only group", function()
            Start(false, true)
            home, instance = false, true
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({ "INSTANCE_CHAT: boosh (42)" }, sent)
        end)

        it("counts one level up when the event has no level", function()
            Start(true, false)
            Fire("PLAYER_LEVEL_UP")
            assert.same({ "GUILD: boosh (42)" }, sent)
        end)

        it("reports a failed send and still tries the next channel", function()
            Start(true, true)
            failOn = "GUILD"
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({ "PARTY: boosh (42)" }, sent)
            assert.same({ "couldn't post to guild." }, addon.messages)
        end)
    end)

    describe("with chat locked", function()
        local function LevelLocked(...)
            locked = true
            for _, level in ipairs({ ... }) do Fire("PLAYER_LEVEL_UP", level) end
            assert.same({}, sent)
        end

        local function Unlock()
            locked = false
            Fire("PLAYER_REGEN_ENABLED")
        end

        it("queues posts and sends them once, in order, after combat", function()
            Start(true, true)
            LevelLocked(42, 43)
            Unlock()
            local expected = { "GUILD: boosh (42)", "PARTY: boosh (42)", "GUILD: boosh (43)", "PARTY: boosh (43)" }
            assert.same(expected, sent)
            Fire("PLAYER_REGEN_ENABLED")
            assert.same(expected, sent)
        end)

        it("skips a party left before the flush", function()
            Start(true, true)
            LevelLocked(42)
            home = false
            Unlock()
            assert.same({ "GUILD: boosh (42)" }, sent)
        end)

        it("skips a guild left before the flush", function()
            Start(true, true)
            LevelLocked(42)
            guild = false
            Unlock()
            assert.same({ "PARTY: boosh (42)" }, sent)
        end)

        it("skips a channel whose option was turned off", function()
            Start(true, true)
            LevelLocked(42)
            boosh.Set("party", false)
            Unlock()
            assert.same({ "GUILD: boosh (42)" }, sent)
        end)

        it("does not add a channel that opened after the level up", function()
            Start(true, true)
            home = false
            LevelLocked(42)
            home = true
            Unlock()
            assert.same({ "GUILD: boosh (42)" }, sent)
        end)

        it("drops posts with a message if chat is still locked at the flush", function()
            Start(true, false)
            LevelLocked(42)
            Fire("PLAYER_REGEN_ENABLED")
            assert.same({ "chat was locked, so deferred Boosh messages weren't sent." }, addon.messages)
            Unlock()
            assert.same({}, sent)
        end)

        it("forgets queued posts when turned off", function()
            Start(true, true)
            LevelLocked(42)
            boosh.Set("enabled", false)
            boosh.Set("enabled", true)
            Unlock()
            assert.same({}, sent)
        end)

        it("forgets queued posts on reset", function()
            Start(true, true)
            LevelLocked(42)
            boosh.ResetDefaults()
            boosh.Set("guild", true)
            boosh.Set("party", true)
            Unlock()
            assert.same({}, sent)
        end)
    end)

    describe("when the game blocks the guild post", function()
        local function Blocked(name) Fire("ADDON_ACTION_BLOCKED", name or "EspiUtils", "UNKNOWN()") end

        it("offers an alert whose click fills in the chat box", function()
            Start(true, true)
            Fire("PLAYER_LEVEL_UP", 42)
            Blocked()
            assert.equal(2, #pushed)
            assert.equal("bewshguild", pushed[2].key)
            assert.same({}, opened)
            pushed[2].onLeftClick()
            assert.same({ "/g boosh (42)" }, opened)
        end)

        it("offers it for a post that waited for combat to end", function()
            Start(true, false)
            locked = true
            Fire("PLAYER_LEVEL_UP", 42)
            locked = false
            Fire("PLAYER_REGEN_ENABLED")
            Blocked()
            assert.equal("bewshguild", pushed[2].key)
        end)

        it("ignores other addons, late blocks and levels without a guild post", function()
            Start(true, true)
            Fire("PLAYER_LEVEL_UP", 42)
            Blocked("OtherAddon")
            now = now + 3
            Blocked()
            boosh.Set("guild", false)
            Fire("PLAYER_LEVEL_UP", 43)
            Blocked()
            assert.equal(2, #pushed) -- the two level-up alerts
        end)

        it("opens the chat box once with the whole story", function()
            Start(false, false)
            boosh.TellStory("guild")
            Blocked()
            Blocked()
            assert.same({}, opened) -- the command's own Enter would still close it
            for _, fn in ipairs(nextFrame) do fn() end
            assert.same({ "/g " .. boosh.Story }, opened)
            assert.same({}, pushed)
        end)

        it("keeps the offer through a long fight", function()
            Start(true, false)
            Fire("PLAYER_LEVEL_UP", 42)
            Blocked()
            assert.is_true(pushed[2].hold)
        end)

        it("catches a block that arrives during the send", function()
            Start(true, false)
            onSend = Blocked
            Fire("PLAYER_LEVEL_UP", 42)
            assert.equal("bewshguild", pushed[2].key)
        end)

        for _, option in ipairs({ "guild", "enabled" }) do
            it("takes the offer back when " .. option .. " is turned off", function()
                Start(true, false)
                Fire("PLAYER_LEVEL_UP", 42)
                boosh.Set(option, false)
                assert.is_true(dismissed.bewshguild)
                Blocked()
                assert.equal(1, #pushed) -- only the level-up alert
            end)
        end

        it("falls back to the older chat box function", function()
            Start(true, false)
            _G.ChatFrameUtil = nil
            _G.ChatFrame_OpenChat = function(text) opened[#opened + 1] = text end
            Fire("PLAYER_LEVEL_UP", 42)
            Blocked()
            pushed[2].onLeftClick()
            assert.same({ "/g boosh (42)" }, opened)
        end)

        it("prints the line to type on a client that can't open the chat box", function()
            Start(true, false)
            _G.ChatFrameUtil = nil
            Fire("PLAYER_LEVEL_UP", 42)
            Blocked()
            pushed[2].onLeftClick()
            assert.same({ "the game blocked the guild post. To post it yourself, type: /g boosh (42)" }, addon.messages)
        end)
    end)

    describe("alert", function()
        it("is pushed on level up with the level", function()
            Start(false, false)
            Fire("PLAYER_LEVEL_UP", 42)
            assert.equal(1, #pushed)
            assert.equal("bewsh", pushed[1].key)
            assert.equal("Boosh!", pushed[1].title)
            assert.equal("You booshed! Level 42.", pushed[1].text)
            assert.equal(6, pushed[1].duration)
            assert.same({ "Why boosh?", boosh.Story }, pushed[1].tooltip)
        end)

        it("leaves the level out when the event has none", function()
            Start(false, false)
            Fire("PLAYER_LEVEL_UP")
            assert.equal("You booshed!", pushed[1].text)
        end)

        it("is not pushed while turned off", function()
            Start(false, false)
            boosh.Set("enabled", false)
            Fire("PLAYER_LEVEL_UP", 42)
            assert.same({}, pushed)
        end)
    end)

    describe("command words", function()
        before_each(function() Start(false, false) end)

        local function Command(action, value)
            addon.messages = {}
            addon.HandleBewshCommand(action, value or "")
            return addon.messages
        end

        it("turns the notification off and on", function()
            assert.same({ "level-up notification off." }, Command("off"))
            assert.is_false(boosh.GetSettings().enabled)
            assert.same({ "level-up notification on." }, Command("on"))
            assert.is_true(boosh.GetSettings().enabled)
        end)

        for _, channel in ipairs({ "guild", "party" }) do
            it("toggles posting to " .. channel, function()
                assert.same({ "posting \"boosh\" to " .. channel .. " on." }, Command(channel))
                assert.is_true(boosh.GetSettings()[channel])
                assert.same({ "posting \"boosh\" to " .. channel .. " off." }, Command(channel))
                assert.is_false(boosh.GetSettings()[channel])
            end)
        end

        it("reports status for no word or status", function()
            boosh.Set("party", true)
            local expected = { "level-up notification on. Guild post off, party post on." }
            assert.same(expected, Command(""))
            assert.same(expected, Command("status"))
        end)

        it("previews the alert on test", function()
            assert.same({}, Command("test"))
            assert.equal("You booshed! Level 41.", previewed[1].text)
            assert.same({}, pushed)
        end)

        it("says when the preview is blocked", function()
            previewable = false
            assert.same({ "Preview available while alive and out of combat." }, Command("test"))
        end)

        it("passes the story target on in any case", function()
            Command("story", "PARTY")
            assert.same({ "PARTY: " .. SENTENCE1, "PARTY: " .. SENTENCE2 }, sent)
        end)

        it("shows the usage for another word", function()
            assert.same({ "use /espiutils boosh " .. boosh.Usage .. "." }, Command("nope"))
        end)
    end)

    describe("story", function()
        before_each(function() Start(false, false) end)

        it("only prints without a target", function()
            boosh.TellStory("")
            assert.same({}, sent)
            assert.same({ SENTENCE1 .. " " .. SENTENCE2 }, addon.messages)
        end)

        it("says the whole story as one message", function()
            boosh.TellStory("say")
            assert.same({ "SAY: " .. SENTENCE1 .. " " .. SENTENCE2 }, sent)
        end)

        it("sends one sentence per message to the party, even with posting off", function()
            boosh.TellStory("party")
            assert.same({ "PARTY: " .. SENTENCE1, "PARTY: " .. SENTENCE2 }, sent)
        end)

        it("sends one sentence per message to the guild", function()
            boosh.TellStory("guild")
            assert.same({ "GUILD: " .. SENTENCE1, "GUILD: " .. SENTENCE2 }, sent)
        end)

        it("says why it can't post without a group or guild", function()
            guild, home = false, false
            boosh.TellStory("party")
            boosh.TellStory("guild")
            assert.same({}, sent)
            assert.same({ "you're not in a group.", "you're not in a guild." }, addon.messages)
        end)

        it("does not post or queue while chat is locked", function()
            locked = true
            boosh.TellStory("party")
            locked = false
            Fire("PLAYER_REGEN_ENABLED")
            assert.same({}, sent)
            assert.same({ "chat is locked right now, try again later." }, addon.messages)
        end)

        it("stops after the first failed sentence", function()
            failOn = "PARTY"
            boosh.TellStory("party")
            assert.same({ "couldn't post to party." }, addon.messages)
        end)

        it("posts nothing for an unknown target", function()
            boosh.TellStory("yell")
            assert.same({}, sent)
            assert.same({ "use /espiutils boosh story [say | party | guild]." }, addon.messages)
        end)
    end)
end)
