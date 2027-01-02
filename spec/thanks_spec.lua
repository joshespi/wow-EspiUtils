-- Unit specs for who Thanks.lua thanks, when, and through which unit, run with:
-- busted spec/thanks_spec.lua

local helpers = require("helpers")

local GLOBALS = { "CreateFrame", "C_ChatInfo", "DoEmote", "C_UnitAuras", "C_Secrets", "C_Timer", "GetTime",
    "GetNumGroupMembers", "InCombatLockdown", "IsInRaid", "IsStealthed", "UnitCastingInfo", "UnitChannelInfo",
    "UnitGUID", "UnitIsAFK", "UnitIsDeadOrGhost", "UnitOnTaxi", "issecretvalue" }

local ME, ANNA, BORIS = "Player-1-ME", "Player-1-ANNA", "Player-2-BORIS"
local SECRET = setmetatable({}, { __tostring = function() return "SECRET" end })

describe("Thanks", function()
    local restore, addon, events, clock, store
    -- Game state the stubs read; tests change it. units: token -> GUID. casters: aura ID -> GUID.
    local units, casters, state, sent, emoteFails, emoteResult

    local function Load()
        addon = helpers.FakeAddon()
        assert(loadfile("Thanks.lua"))("EspiUtils", addon)
    end

    -- Loads the module turned on, past the quiet time after login.
    local function Start()
        Load()
        store = { enabled = true }
        assert.is_nil(addon.InitializeThanks(store))
        events.Fire("PLAYER_ENTERING_WORLD")
        clock.Advance(5)
    end

    local nextID = 0
    -- A long buff; fields replace its values, and a field set to "none" is left out.
    local function Aura(fields)
        nextID = nextID + 1
        local aura = { name = "Fortitude", isHelpful = true, duration = 3600, sourceUnit = "target",
            auraInstanceID = nextID }
        for k, v in pairs(fields or {}) do
            if v == "none" then v = nil end
            aura[k] = v
        end
        return aura
    end

    local function Gain(...) events.Fire("UNIT_AURA", "player", { addedAuras = { ... } }) end

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        events, clock = helpers.FakeEvents(), helpers.FakeClock(1000)
        units, casters, sent, emoteFails = { player = ME, target = ANNA }, {}, {}, false
        emoteResult = nil
        state = { members = 0 }
        local function Is(key) return function() return state[key] or false end end
        _G.CreateFrame = events.CreateFrame
        _G.C_Timer, _G.GetTime = clock.C_Timer, clock.GetTime
        _G.issecretvalue = function(value) return value == SECRET end
        _G.C_Secrets = { ShouldAurasBeSecret = Is("aurasSecret") }
        _G.C_UnitAuras = { GetAuraCasterGUID = function(unit, id)
            assert.equal("player", unit)
            if casters[id] == "error" then error("no such aura") end
            return casters[id]
        end }
        _G.C_ChatInfo = { PerformEmote = function(emote, target)
            assert.equal("THANK", emote)
            -- Checked after the call too: the module swallows errors raised in here.
            sent[#sent + 1] = { unit = target, guid = units[target], at = clock.GetTime() }
            if emoteFails then error("blocked") end
            return emoteResult
        end }
        _G.DoEmote = nil
        _G.UnitGUID = function(unit) return units[unit] end
        _G.InCombatLockdown = Is("combat")
        _G.IsInRaid = Is("raid")
        _G.GetNumGroupMembers = function() return state.members end
        _G.IsStealthed, _G.UnitIsAFK = Is("stealthed"), Is("afk")
        _G.UnitIsDeadOrGhost, _G.UnitOnTaxi = Is("dead"), Is("taxi")
        _G.UnitCastingInfo, _G.UnitChannelInfo = Is("casting"), Is("channeling")
    end)

    after_each(function()
        restore()
        -- The rule that matters most: without a target the emote goes to your current target.
        for _, emote in ipairs(sent) do
            assert.is_string(emote.unit)
            assert.is_truthy(emote.guid, "emote at a unit that is nobody")
        end
    end)

    -- The GUIDs thanked after enough time for everything queued.
    local function Thanked()
        clock.Advance(60)
        local guids = {}
        for i, emote in ipairs(sent) do guids[i] = emote.guid end
        return guids
    end

    describe("thanks", function()
        before_each(Start)

        it("a stranger with a unit, once, 1 to 2 seconds later", function()
            Gain(Aura())
            clock.Advance(0.99)
            assert.same({}, sent)
            clock.Advance(1.1)
            assert.equal(1, #sent)
            assert.equal("target", sent[1].unit)
            assert.same({ ANNA }, Thanked())
        end)

        it("a party member", function()
            units.party2 = BORIS
            Gain(Aura({ sourceUnit = "party2" }))
            assert.same({ BORIS }, Thanked())
            assert.equal("party2", sent[1].unit)
        end)

        it("a buff of exactly 300 seconds", function()
            Gain(Aura({ duration = 300 }))
            assert.same({ ANNA }, Thanked())
        end)

        it("a caster known only by GUID, through a nameplate", function()
            units.nameplate7 = BORIS
            local aura = Aura({ sourceUnit = "none" })
            casters[aura.auraInstanceID] = BORIS
            Gain(aura)
            assert.same({ BORIS }, Thanked())
            assert.equal("nameplate7", sent[1].unit)
        end)

        it("a stranger outside your raid", function()
            state.raid, state.members = true, 2
            units.raid1, units.raid2 = ME, BORIS
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)
    end)

    describe("does not thank", function()
        before_each(Start)

        local function Ignores(name, fields, setup)
            it(name, function()
                if setup then setup() end
                Gain(Aura(fields))
                assert.same({}, Thanked())
            end)
        end

        Ignores("yourself", { sourceUnit = "player" })
        Ignores("an NPC", nil, function() units.target = "Creature-0-1" end)
        Ignores("a pet", nil, function() units.target = "Pet-0-1" end)
        Ignores("for a harmful aura", { isHelpful = false })
        Ignores("for 299 seconds", { duration = 299 })
        Ignores("for a buff without an end", { duration = 0 })
        Ignores("an unknown caster", { sourceUnit = "none" })
        Ignores("when your own GUID is hidden", nil, function() units.player = SECRET end)
        Ignores("a raid member", nil, function()
            state.raid, state.members = true, 2
            units.raid1, units.raid2 = ME, ANNA
        end)
        Ignores("anyone in a raid with a hidden member", nil, function()
            state.raid, state.members = true, 2
            units.raid1, units.raid2 = ME, SECRET
        end)
        Ignores("anyone in a raid of unknown size", nil, function() state.raid = true end)

        it("when looking up the caster raises an error", function()
            local aura = Aura({ sourceUnit = "none" })
            casters[aura.auraInstanceID] = "error"
            Gain(aura)
            assert.same({}, Thanked())
        end)

        it("a caster with no unit to emote at", function()
            local aura = Aura({ sourceUnit = "none" })
            casters[aura.auraInstanceID] = BORIS
            Gain(aura)
            assert.same({}, Thanked())
        end)

        it("for a full update", function()
            events.Fire("UNIT_AURA", "player", { isFullUpdate = true, addedAuras = { Aura() } })
            assert.same({}, Thanked())
        end)

        it("for a refresh, or an update without a payload", function()
            events.Fire("UNIT_AURA", "player", { updatedAuraInstanceIDs = { 1 } })
            events.Fire("UNIT_AURA", "player")
            assert.same({}, Thanked())
        end)
    end)

    describe("with hidden values", function()
        before_each(Start)

        for _, field in ipairs({ "isHelpful", "duration", "sourceUnit", "auraInstanceID" }) do
            it("skips a buff whose " .. field .. " is hidden", function()
                Gain(Aura({ [field] = SECRET }))
                assert.same({}, Thanked())
            end)
        end

        it("skips hidden payloads, lists, auras and casters", function()
            events.Fire("UNIT_AURA", "player", SECRET)
            events.Fire("UNIT_AURA", "player", { addedAuras = SECRET })
            events.Fire("UNIT_AURA", "player", { isFullUpdate = SECRET, addedAuras = { Aura() } })
            Gain(SECRET)
            local aura = Aura({ sourceUnit = "none" })
            casters[aura.auraInstanceID] = SECRET
            Gain(aura)
            assert.same({}, Thanked())
        end)

        it("stays quiet when your own state is hidden", function()
            state.afk = SECRET
            Gain(Aura())
            assert.same({}, Thanked())
        end)
    end)

    describe("stays quiet", function()
        it("for 5 seconds after entering the world", function()
            Start()
            events.Fire("PLAYER_ENTERING_WORLD")
            clock.Advance(4.9)
            Gain(Aura())
            assert.same({}, Thanked())
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        it("before the first loading screen ends", function()
            Load()
            addon.InitializeThanks({ enabled = true })
            clock.Advance(60)
            Gain(Aura())
            assert.same({}, Thanked())
        end)

        it("when a loading screen comes before the emote", function()
            Start()
            Gain(Aura())
            events.Fire("PLAYER_ENTERING_WORLD")
            assert.same({}, Thanked())
        end)

        for _, key in ipairs({ "combat", "aurasSecret" }) do
            it("for a buff gained during " .. key, function()
                Start()
                state[key] = true
                Gain(Aura())
                state[key] = false
                assert.same({}, Thanked())
            end)
        end

        for _, key in ipairs({ "combat", "aurasSecret", "dead", "afk", "stealthed", "taxi" }) do
            it("when " .. key .. " starts before the emote, also afterwards", function()
                Start()
                Gain(Aura())
                state[key] = true
                clock.Advance(3)
                state[key] = false
                assert.same({}, Thanked())
            end)
        end

        it("when a fight starts and ends before the emote", function()
            Start()
            Gain(Aura())
            events.Fire("PLAYER_REGEN_DISABLED")
            assert.same({}, Thanked())
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        it("when turned on within 5 seconds of entering the world", function()
            Load()
            addon.InitializeThanks({ enabled = false })
            events.Fire("PLAYER_ENTERING_WORLD")
            addon.Thanks.SetEnabled(true)
            clock.Advance(4.9)
            Gain(Aura())
            assert.same({}, Thanked())
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        it("when the caster joined your raid before the emote", function()
            Start()
            Gain(Aura())
            state.raid, state.members, units.raid1 = true, 1, ANNA
            assert.same({}, Thanked())
        end)
    end)

    describe("timing", function()
        before_each(Start)

        it("sends one emote for three buffs from one player", function()
            Gain(Aura(), Aura())
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        it("thanks the same player again only after 5 minutes", function()
            Gain(Aura())
            clock.Advance(2.1)
            clock.Advance(sent[1].at + 299 - clock.GetTime())
            Gain(Aura())
            clock.Advance(1.1) -- just over, as the random wait leaves rounding errors
            assert.equal(1, #sent)
            Gain(Aura())
            assert.same({ ANNA, ANNA }, Thanked())
        end)

        it("leaves 3 seconds between two players", function()
            units.focus = BORIS
            Gain(Aura(), Aura({ sourceUnit = "focus" }))
            assert.same({ ANNA, BORIS }, Thanked())
            assert.is_true(sent[2].at - sent[1].at >= 3)
        end)

        it("queues at most 5 players", function()
            local auras = {}
            for i = 1, 7 do
                units["nameplate" .. i] = "Player-3-" .. i
                auras[i] = Aura({ sourceUnit = "nameplate" .. i })
            end
            events.Fire("UNIT_AURA", "player", { addedAuras = auras })
            assert.equal(5, #Thanked())
        end)

        for _, key in ipairs({ "casting", "channeling" }) do
            it("waits while you are " .. key, function()
                Gain(Aura())
                state[key] = true
                clock.Advance(6)
                assert.same({}, sent)
                state[key] = false
                clock.Advance(1.1)
                assert.equal(1, #sent)
            end)
        end

        it("gives up after 10 seconds of casting", function()
            Gain(Aura())
            state.casting = true
            clock.Advance(14)
            state.casting = false
            assert.same({}, Thanked())
        end)

        it("tries a player again when the emote failed, without a message", function()
            emoteFails = true
            Gain(Aura())
            clock.Advance(5)
            emoteFails = false
            Gain(Aura())
            assert.same({ ANNA, ANNA }, Thanked())
            assert.same({}, addon.messages)
        end)
    end)

    describe("the emote's answer", function()
        before_each(Start)

        for name, case in pairs({
            ["false is a refusal, so the player is tried again"] = { false, { ANNA, ANNA } },
            ["true is a thank-you"] = { true, { ANNA } },
            ["a hidden one is taken as a thank-you"] = { SECRET, { ANNA } },
        }) do
            it(name, function()
                emoteResult = case[1]
                Gain(Aura())
                clock.Advance(5)
                Gain(Aura())
                assert.same(case[2], Thanked())
            end)
        end
    end)

    describe("the unit", function()
        before_each(Start)

        it("is not used once it is someone else", function()
            Gain(Aura())
            units.target = BORIS
            assert.same({}, Thanked())
        end)

        it("is replaced by another one of the same player", function()
            Gain(Aura())
            units.target, units.mouseover = BORIS, ANNA
            assert.same({ ANNA }, Thanked())
            assert.equal("mouseover", sent[1].unit)
        end)
    end)

    describe("settings", function()
        it("are off by default, and listen only for loading screens", function()
            Load()
            store = {}
            addon.InitializeThanks(store)
            assert.same({ enabled = false }, store)
            assert.same({ "PLAYER_ENTERING_WORLD" }, events.registered)
        end)

        it("replace a damaged value with the default", function()
            Load()
            store = { enabled = "yes" }
            addon.InitializeThanks(store)
            assert.is_false(store.enabled)
        end)

        it("work at once when turned on", function()
            Load()
            store = {}
            addon.InitializeThanks(store)
            events.Fire("PLAYER_ENTERING_WORLD")
            clock.Advance(5)
            addon.Thanks.SetEnabled(true)
            assert.is_true(store.enabled)
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        for name, turnOff in pairs({
            SetEnabled = function() addon.Thanks.SetEnabled(false) end,
            ResetDefaults = function() addon.Thanks.ResetDefaults() end,
        }) do
            it("drop what is waiting when turned off with " .. name, function()
                Start()
                Gain(Aura())
                turnOff()
                Gain(Aura())
                assert.is_false(store.enabled)
                assert.same({}, Thanked())
            end)
        end

        it("don't hurry a new buff with a timer from before they were turned off", function()
            Start()
            Gain(Aura())
            clock.Advance(0.9)
            addon.Thanks.SetEnabled(false)
            addon.Thanks.SetEnabled(true)
            local gained = clock.GetTime()
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
            assert.is_true(sent[1].at - gained >= 1)
        end)
    end)

    describe("on another client", function()
        local function Unsupported()
            Load()
            store = { enabled = true }
            assert.equal("unsupported", addon.InitializeThanks(store))
            addon.Thanks.SetEnabled(true)
            assert.same({}, events.registered)
        end

        it("is unsupported without aura functions", function()
            _G.C_UnitAuras = nil
            Unsupported()
        end)

        it("is unsupported without an emote function", function()
            _G.C_ChatInfo = nil
            Unsupported()
        end)

        it("is unsupported without UnitGUID", function()
            _G.UnitGUID = nil
            Unsupported()
        end)

        it("thanks nobody in a raid whose size it can't ask for", function()
            _G.GetNumGroupMembers = nil
            Start()
            state.raid = true
            Gain(Aura())
            assert.same({}, Thanked())
        end)

        it("uses DoEmote where there is nothing newer", function()
            _G.DoEmote, _G.C_ChatInfo = _G.C_ChatInfo.PerformEmote, nil
            Start()
            Gain(Aura())
            assert.same({ ANNA }, Thanked())
        end)

        it("works without the optional functions", function()
            for _, name in ipairs({ "C_Secrets", "IsInRaid", "IsStealthed", "UnitCastingInfo",
                "UnitChannelInfo", "UnitIsAFK", "UnitIsDeadOrGhost", "UnitOnTaxi" }) do
                _G[name] = nil
            end
            _G.C_UnitAuras = {}
            Start()
            Gain(Aura({ sourceUnit = "none" }), Aura())
            assert.same({ ANNA }, Thanked())
        end)
    end)

    describe("command", function()
        before_each(function()
            Load()
            store = {}
            addon.InitializeThanks(store)
        end)

        it("turns it on and off", function()
            addon.HandleThanksCommand("on", "")
            assert.is_true(store.enabled)
            addon.HandleThanksCommand("off", "")
            assert.is_false(store.enabled)
            assert.same({ "thanking players who buff you is on.", "thanking players who buff you is off." },
                addon.messages)
        end)

        it("shows the status, and the usage for an unknown word", function()
            addon.HandleThanksCommand("", "")
            addon.HandleThanksCommand("status", "")
            addon.HandleThanksCommand("dance", "")
            assert.matches("^off%. When on", addon.messages[1])
            assert.equal(addon.messages[1], addon.messages[2])
            assert.equal("use /espiutils thanks [on | off | status].", addon.messages[3])
        end)
    end)
end)
