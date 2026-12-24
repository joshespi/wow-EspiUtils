-- Unit specs for chat posting in Bewsh.lua, run with: busted spec/bewsh_spec.lua

local helpers = require("helpers")

local SENTENCE1 = "Everyone says \"ding\" when they level, a habit from the EverQuest days."
local SENTENCE2 = "Back in vanilla WoW, Espi joked that it's really more of a \"boosh\" noise, and it stuck."

describe("Bewsh chat", function()
    local restore, addon, boosh, events
    -- Game state the stubs read; tests change it.
    local sent, locked, guild, home, raid, instance, failOn

    local function Fire(...) events.Fire(...) end

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "C_ChatInfo", "SendChatMessage", "IsInGroup",
            "IsInRaid", "IsInGuild", "UnitLevel", "LE_PARTY_CATEGORY_HOME", "LE_PARTY_CATEGORY_INSTANCE" })
        events, sent = helpers.FakeEvents(), {}
        locked, guild, home, raid, instance, failOn = false, true, true, false, false, nil
        _G.CreateFrame = events.CreateFrame
        _G.LE_PARTY_CATEGORY_HOME, _G.LE_PARTY_CATEGORY_INSTANCE = 1, 2
        _G.C_ChatInfo = {
            InChatMessagingLockdown = function() return locked end,
            SendChatMessage = function(message, channel)
                if channel == failOn then error("blocked") end
                sent[#sent + 1] = channel .. ": " .. message
            end,
        }
        _G.IsInGroup = function(category)
            if category == 2 then return instance end
            return home
        end
        _G.IsInRaid = function() return raid end
        _G.IsInGuild = function() return guild end
        _G.UnitLevel = function() return 41 end
        addon = helpers.FakeAddon({ Banner = { Push = function() end, Dismiss = function() end } })
        assert(loadfile("Bewsh.lua"))("EspiUtils", addon)
        boosh = addon.Bewsh
    end)
    after_each(function() restore() end)

    local function Start(toGuild, toParty)
        addon.InitializeBewsh({ bewsh = { guild = toGuild, party = toParty } })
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
