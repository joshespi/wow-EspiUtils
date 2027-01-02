-- Unit specs for ClassBuffs.lua, run with: busted spec/classbuffs_spec.lua
-- Fake units carry auras, and UNIT_AURA is delivered only to the frames registered for it.
-- The reminder API is the real one, except that Update only counts its calls.

local helpers = require("helpers")

local GLOBALS = {
    "CreateFrame", "C_Spell", "C_UnitAuras", "C_Timer", "C_Secrets", "issecretvalue", "wipe", "unpack",
    "GetTime", "IsPlayerSpell", "IsSpellKnown", "IsInRaid", "IsInGroup", "GetNumGroupMembers",
    "UnitExists", "UnitIsUnit", "UnitIsConnected", "UnitIsDeadOrGhost", "UnitIsVisible",
    "UnitInRange", "UnitPowerType", "UnitPowerMax", "C_SpellBook", "UnitName", "IsPlayerInWorld", "UnitGUID",
    "SPELL_FAILED_AURA_BOUNCED",
}

local SECRET = {} -- what the fake client treats as a secret value

local SPELLS = {
    [1243] = "Power Word: Fortitude", [21562] = "Prayer of Fortitude", [588] = "Inner Fire",
    [1459] = "Arcane Intellect", [23028] = "Arcane Brilliance", [168] = "Frost Armor",
    [467] = "Thorns", [6673] = "Battle Shout", [11549] = "Battle Shout",
    [19740] = "Blessing of Might", [19742] = "Blessing of Wisdom",
}

describe("ClassBuffs", function()
    local restore, addon, w, timer, events

    -- A member who is connected, alive, visible, in range and has mana.
    local function Unit(name)
        return { name = name, connected = true, visible = true, inRange = true, checkedRange = true, power = 0, auras = {} }
    end

    local function Give(unit, spell, left, extra)
        w.lastId = w.lastId + 1
        local aura = { name = spell, expirationTime = left and (w.now + left) or 0,
            auraInstanceID = w.lastId, mine = true }
        for k, v in pairs(extra or {}) do aura[k] = v end
        w.units[unit].auras[spell] = aura
        return aura
    end

    -- opts: class, known (set of spell IDs, default all of SPELLS), party (names), raid (names,
    -- raid1 is the player), lead, unknown (an event the client raises an error for)
    local function Load(opts)
        w = { now = 1000, lastId = 0, units = { player = Unit("Me") }, reads = {},
            updates = 0, raid = opts.raid ~= nil, known = opts.known }
        for i, name in ipairs(opts.party or {}) do w.units["party" .. i] = Unit(name) end
        for i, name in ipairs(opts.raid or {}) do w.units["raid" .. i] = Unit(name) end
        if w.raid then w.units.raid1 = w.units.player end

        timer = helpers.FakeTimer()
        _G.C_Timer = timer.C_Timer
        _G.issecretvalue = function(v) return v == SECRET end
        _G.C_Secrets = { ShouldAurasBeSecret = function() return w.hidden end }
        _G.wipe = helpers.Wipe
        _G.unpack = unpack or rawget(table, "unpack")
        _G.GetTime = function() return w.now end
        _G.IsPlayerSpell = function(id) return SPELLS[id] ~= nil and (not w.known or w.known[id] == true) end
        _G.IsSpellKnown = nil
        _G.C_SpellBook = nil
        _G.IsInRaid = function() return w.raid end
        _G.IsInGroup = function() return w.raid or w.units.party1 ~= nil end
        _G.GetNumGroupMembers = function() return opts.raid and #opts.raid or 0 end
        _G.UnitExists = function(u) return w.units[u] ~= nil end
        _G.UnitIsUnit = function(a, b) return w.units[a] == w.units[b] end
        _G.UnitIsConnected = function(u) return w.units[u].connected end
        _G.UnitIsDeadOrGhost = function(u) return w.units[u].dead or false end
        _G.UnitIsVisible = function(u) return w.units[u].visible end
        _G.UnitInRange = function(u) return w.units[u].inRange, w.units[u].checkedRange end
        _G.UnitPowerType = function(u) return w.units[u].power end
        _G.UnitPowerMax = nil
        _G.UnitName = function(u) return w.units[u].name, w.units[u].realm end
        _G.IsPlayerInWorld = function() return false end
        _G.C_Spell = {
            GetSpellName = function(id) return SPELLS[id] end,
            GetSpellTexture = function(id) return "texture" .. id end,
        }
        _G.C_UnitAuras = {
            GetAuraDataBySpellName = function(unit, name, filter)
                w.reads[unit] = (w.reads[unit] or 0) + 1
                local aura = w.units[unit].auras[name]
                if aura and filter:find("PLAYER") and not aura.mine then return nil end
                return aura
            end,
        }
        events = helpers.FakeEvents()
        if opts.unknown then events.unknown[opts.unknown] = true end
        _G.CreateFrame = events.CreateFrame

        addon = helpers.FakeAddon({
            PlayerClass = opts.class,
            Banner = {
                InCombat = function() return w.combat or false end,
                OnVisibilityChanged = function() end,
            },
        })
        w.options = helpers.LoadBuffReminder(addon, function(api)
            api.Update = function() w.updates = w.updates + 1 end
        end)
        assert(loadfile("ClassBuffs.lua"))("EspiUtils", addon)
        addon.InitializeRebuff({ lead = opts.lead })
    end

    local function Fire(...) events.Fire(...) end

    -- Whether UNIT_AURA is registered for every unit, not just the player and party.
    local function GlobalAuras()
        for _, frame in ipairs(events.frames) do
            if frame.registered.UNIT_AURA == true then return true end
        end
        return false
    end

    local function Evaluate() return w.options.evaluate() end

    -- Fires UNIT_AURA and returns whether it led to a reminder update; reads restart at zero.
    local function Aura(unit, info)
        local before = w.updates
        w.reads = {}
        Fire("UNIT_AURA", unit, info)
        timer.Flush()
        return w.updates > before
    end

    before_each(function() restore = helpers.SaveGlobals(GLOBALS) end)
    after_each(function() restore() end)

    describe("missing and expiring buffs", function()
        before_each(function()
            Load({ class = "PRIEST", party = { "Bob" } })
            Give("player", "Power Word: Fortitude")
            Give("party1", "Power Word: Fortitude")
            Give("player", "Inner Fire")
        end)

        it("reports nothing when every buff is present, and checks the group again in 3 seconds", function()
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)
        end)

        it("reports a missing self buff, with its spell's icon", function()
            w.units.player.auras["Inner Fire"] = nil
            local text, icon = Evaluate()
            assert.equals("Inner Fire missing", text)
            assert.equals("texture588", icon)
        end)

        it("names the group member missing a group buff, but not yourself", function()
            w.units.party1.auras = {}
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
            w.units.player.auras["Power Word: Fortitude"] = nil
            Aura("player")
            assert.equals("Power Word: Fortitude missing", (Evaluate()))
        end)

        it("counts the group version of a buff", function()
            w.units.party1.auras = {}
            Give("party1", "Prayer of Fortitude")
            assert.is_nil((Evaluate()))
        end)

        it("counts down an expiring self buff", function()
            Give("player", "Inner Fire", 90)
            local text, _, delay = Evaluate()
            assert.equals("Inner Fire expires in 1:30", text)
            assert.equals(1, delay)
        end)

        it("counts down the group buff with the least time left", function()
            Give("player", "Inner Fire", 90)
            Give("party1", "Power Word: Fortitude", 45)
            assert.equals("Power Word: Fortitude on Bob expires in 0:45", (Evaluate()))
        end)

        it("waits until a buff comes within the lead when alone", function()
            Load({ class = "PRIEST" })
            Give("player", "Inner Fire", 500)
            Give("player", "Power Word: Fortitude", 300)
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(180, delay)
        end)

        it("counts another caster's version the player doesn't know", function()
            w.known = { [1243] = true, [588] = true }
            Fire("SPELLS_CHANGED")
            w.units.party1.auras = {}
            Give("party1", "Prayer of Fortitude")
            assert.is_nil((Evaluate()))
            Give("party1", "Prayer of Fortitude", 60)
            Aura("party1")
            assert.equals("Power Word: Fortitude on Bob expires in 1:00", (Evaluate()))
        end)

        it("knows spells through C_SpellBook when the old functions are gone", function()
            _G.IsPlayerSpell = nil
            _G.C_SpellBook = { IsSpellKnown = function(id) return id == 588 end }
            Fire("SPELLS_CHANGED")
            w.units.player.auras = {}
            assert.equals("Inner Fire missing", (Evaluate()))
        end)

        it("does not scan a buff whose spells the player doesn't know", function()
            w.known = { [588] = true }
            Fire("SPELLS_CHANGED")
            w.units.party1.auras = {}
            w.reads = {}
            assert.is_nil((Evaluate()))
            assert.is_nil(w.reads.party1)
        end)
    end)

    describe("unreachable members", function()
        local away = {
            ["out of range"] = { "inRange", false },
            ["disconnected"] = { "connected", false },
            ["dead"] = { "dead", true },
            ["not visible"] = { "visible", false },
        }
        for name, change in pairs(away) do
            it("skips a member " .. name .. " and reads them again on return", function()
                Load({ class = "PRIEST", party = { "Bob" } })
                Give("player", "Power Word: Fortitude")
                Give("player", "Inner Fire")
                Give("party1", "Power Word: Fortitude")
                assert.is_nil((Evaluate()))

                local bob = w.units.party1
                local was = bob[change[1]]
                bob[change[1]] = change[2]
                bob.auras = {} -- changes unseen: no event
                w.reads = {}
                assert.is_nil((Evaluate()))
                assert.is_nil(w.reads.party1)

                bob[change[1]] = was
                assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
            end)
        end
    end)

    describe("members coming and going", function()
        local bob

        before_each(function()
            Load({ class = "PRIEST", party = { "Bob" } })
            Give("player", "Power Word: Fortitude")
            Give("player", "Inner Fire")
            bob = w.units.party1
        end)

        it("drops the reminder for a member who leaves range, and keeps checking", function()
            local text, _, delay = Evaluate()
            assert.equals("Power Word: Fortitude missing on Bob", text)
            assert.equals(3, delay)

            bob.inRange = false
            text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)
        end)

        it("notices a buffed member who leaves and returns unbuffed", function()
            Give("party1", "Power Word: Fortitude")
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)

            bob.inRange = false
            bob.auras = {} -- unseen: no event
            text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)
            bob.inRange = true
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
        end)

        it("reports a member who returns unbuffed, until buffed", function()
            bob.inRange = false
            assert.is_nil((Evaluate()))
            bob.inRange = true
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))

            Give("party1", "Power Word: Fortitude")
            Aura("party1")
            assert.is_nil((Evaluate()))
        end)

        it("ignores the aura events of a member out of range", function()
            bob.inRange = false
            assert.is_nil((Evaluate()))
            assert.is_false(Aura("party1"))
            assert.is_false(Aura("party1", { isFullUpdate = true }))
        end)

        it("keeps checking for an unreachable member while a self buff is missing", function()
            bob.inRange = false
            w.units.player.auras["Inner Fire"] = nil
            local text, _, delay = Evaluate()
            assert.equals("Inner Fire missing", text)
            assert.equals(3, delay)
        end)

        it("keeps an earlier check for a buff about to come within the lead", function()
            bob.inRange = false
            Give("player", "Inner Fire", 122)
            assert.equals(2, (select(3, Evaluate())))
            Give("player", "Inner Fire", 500)
            Aura("player")
            assert.equals(3, (select(3, Evaluate())))
        end)

        it("does not recheck a group buff missing while solo", function()
            Load({ class = "PRIEST" })
            local text, _, delay = Evaluate()
            assert.equals("Power Word: Fortitude missing", text)
            assert.is_nil(delay)
        end)

        it("counts a secret range as in range", function()
            bob.inRange, bob.checkedRange = false, SECRET
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
            bob.inRange, bob.checkedRange = SECRET, true
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
        end)
    end)

    describe("mana-only buffs", function()
        it("skips members without a mana bar", function()
            Load({ class = "MAGE", party = { "Grunt", "Cleric" } })
            w.units.party1.power = 1 -- rage
            Give("player", "Arcane Intellect")
            Give("player", "Frost Armor")
            Give("party2", "Arcane Intellect")
            assert.is_nil((Evaluate()))
            assert.is_nil(w.reads.party1)

            w.units.party2.auras = {}
            Aura("party2")
            assert.equals("Arcane Intellect missing on Cleric", (Evaluate()))
        end)
    end)

    describe("a buff the game refuses for a stronger one", function()
        local BOUNCED = "A more powerful spell is already active"

        before_each(function()
            Load({ class = "MAGE", party = { "Bob", "Cleric" } })
            _G.SPELL_FAILED_AURA_BOUNCED = BOUNCED
            _G.UnitGUID = function(u) return "guid-" .. w.units[u].name end
            Give("player", "Arcane Intellect")
            Give("player", "Frost Armor")
            Give("party2", "Arcane Intellect")
        end)

        local function Cast(target, id) Fire("UNIT_SPELLCAST_SENT", "player", target, "cast", id or 1459) end
        local function Refuse(message) Fire("UI_ERROR_MESSAGE", 1, message or BOUNCED) end

        it("is not reported on that player for 10 minutes", function()
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
            Cast("Bob")
            local before = w.updates
            Refuse()
            timer.Flush()
            assert.is_true(w.updates > before)
            assert.is_nil((Evaluate()))
            w.now = w.now + 601
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
        end)

        it("is still reported on others", function()
            Cast("Bob")
            Refuse()
            w.units.party2.auras = {}
            Aura("party2")
            assert.equals("Arcane Intellect missing on Cleric", (Evaluate()))
        end)

        it("ignores other errors, other spells, late errors and strangers", function()
            Cast("Bob")
            Refuse("Out of range")
            w.now = w.now + 5
            Refuse()
            Cast("Bob")
            Cast("Bob", 133)
            Refuse()
            Cast("Stranger")
            Refuse()
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
        end)

        it("is not reported as expiring either", function()
            Give("party1", "Arcane Intellect", 60)
            assert.truthy((Evaluate()):find("expires", 1, true))
            Cast("Bob")
            Refuse()
            assert.is_nil((Evaluate()))
        end)

        it("is checked again when the 10 minutes end", function()
            Load({ class = "MAGE" })
            Give("player", "Frost Armor")
            Cast("Me")
            Refuse()
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(600, delay)
        end)

        it("tells members with the same name apart by realm", function()
            w.units.party1.realm = "Other"
            w.units.party2.name = "Bob"
            _G.UnitGUID = function(u) return "guid-" .. u end
            Cast("Bob") -- could be either
            Refuse()
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
            Cast("Bob-Other")
            Refuse()
            assert.is_nil((Evaluate()))
        end)

        it("counts a self buff only when it was cast on yourself", function()
            Load({ class = "DRUID", party = { "Tank" } })
            Cast("Tank", 467)
            Refuse()
            Cast("Stranger", 467)
            Refuse()
            assert.equals("Thorns missing", (Evaluate()))
            Cast(nil, 467) -- the client may give no target name
            Refuse()
            assert.is_nil((Evaluate()))
        end)

        it("is still reported when the client lacks GUIDs or the error text", function()
            _G.UnitGUID = nil
            Cast("Bob")
            Refuse()
            _G.UnitGUID = function() return SECRET end
            Cast("Bob")
            Refuse()
            _G.UnitGUID = function(u) return "guid-" .. u end
            _G.SPELL_FAILED_AURA_BOUNCED = nil
            Cast("Bob")
            Refuse()
            Fire("UI_ERROR_MESSAGE", 1, nil)
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
        end)

        it("copes with secret values", function()
            Cast(SECRET)
            Refuse()
            Cast("Bob", SECRET)
            Refuse()
            Cast("Bob")
            Refuse(SECRET)
            assert.equals("Arcane Intellect missing on Bob", (Evaluate()))
        end)
    end)

    describe("Paladin blessings", function()
        before_each(function() Load({ class = "PALADIN", party = { "Bob" } }) end)

        it("reports nothing for a blessing that is gone", function()
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)
        end)

        it("reports an expiring blessing when its target comes back into reach", function()
            Give("party1", "Blessing of Might", 60)
            w.units.party1.visible = false
            local text, _, delay = Evaluate()
            assert.is_nil(text)
            assert.equals(3, delay)
            w.units.party1.visible = true
            assert.equals("Blessing of Might on Bob expires in 1:00", (Evaluate()))
        end)

        it("reports an expiring blessing you cast", function()
            Give("party1", "Blessing of Might", 60)
            assert.equals("Blessing of Might on Bob expires in 1:00", (Evaluate()))
        end)

        it("ignores a blessing someone else cast", function()
            Give("party1", "Blessing of Might", 60, { mine = false })
            assert.is_nil((Evaluate()))
        end)
    end)

    describe("aura events", function()
        local fort

        before_each(function()
            Load({ class = "PRIEST", party = { "Bob" } })
            Give("player", "Power Word: Fortitude")
            Give("player", "Inner Fire")
            fort = Give("party1", "Power Word: Fortitude")
            assert.is_nil((Evaluate()))
            w.units.party1.auras = {}
        end)

        -- Bob's buff is gone; this is what the reminder says when the event made it reread.
        local function Reread() return (Evaluate()) == "Power Word: Fortitude missing on Bob" end

        it("rereads without a payload, only for that unit", function()
            assert.is_true(Aura("party1"))
            assert.is_true(Reread())
            assert.is_nil(w.reads.player)
        end)

        it("rereads on a full update", function()
            assert.is_true(Aura("party1", { isFullUpdate = true }))
            assert.is_true(Reread())
        end)

        it("ignores a payload that cannot touch a tracked buff", function()
            assert.is_false(Aura("party1", {
                addedAuras = { { name = "Renew" } },
                updatedAuraInstanceIDs = { 900 },
                removedAuraInstanceIDs = { 901 },
            }))
            assert.is_false(Reread())
            assert.is_nil(w.reads.party1)
        end)

        it("rereads when a tracked buff is added", function()
            assert.is_true(Aura("party1", { addedAuras = { { name = "Prayer of Fortitude" } } }))
            assert.is_true(Reread())
        end)

        it("rereads when the tracked aura is removed", function()
            assert.is_true(Aura("party1", { removedAuraInstanceIDs = { fort.auraInstanceID } }))
            assert.is_true(Reread())
        end)

        it("rereads when the tracked aura is updated", function()
            assert.is_true(Aura("party1", { updatedAuraInstanceIDs = { fort.auraInstanceID } }))
            assert.is_true(Reread())
        end)

        it("rereads when an added name is secret", function()
            assert.is_true(Aura("party1", { addedAuras = { { name = SECRET } } }))
            assert.is_true(Reread())
        end)

        it("rereads when a removed instance ID is secret", function()
            assert.is_true(Aura("party1", { removedAuraInstanceIDs = { SECRET } }))
            assert.is_true(Reread())
        end)

        it("rescans when the payload or any of its fields is hidden", function()
            assert.is_true(Aura("party1", SECRET))
            for _, field in ipairs({ "isFullUpdate", "addedAuras", "updatedAuraInstanceIDs", "removedAuraInstanceIDs" }) do
                -- Each event drops the unit's cache: fill it again.
                Evaluate()
                assert.is_true(Aura("party1", { [field] = SECRET }), field)
            end
            Evaluate()
            assert.is_true(Aura("party1", { addedAuras = { SECRET } }))
        end)

        it("counts any removal when the tracked aura had no instance ID", function()
            w.units.party1.auras["Power Word: Fortitude"] = { expirationTime = 0 }
            Aura("party1")
            assert.is_nil((Evaluate()))
            w.units.party1.auras = {}
            assert.is_true(Aura("party1", { removedAuraInstanceIDs = { 900 } }))
            assert.is_true(Reread())
        end)
    end)

    describe("a class that buffs only itself", function()
        it("reports Battle Shout when a higher rank has replaced rank 1", function()
            Load({ class = "WARRIOR", known = {} })
            assert.is_nil((Evaluate()))
            Load({ class = "WARRIOR", known = { [11549] = true } })
            local text, icon, _, action = Evaluate()
            assert.equals("Battle Shout missing", text)
            assert.equals("texture6673", icon)
            assert.equals("Battle Shout", action.spell)
        end)

        it("ignores other party members' aura events", function()
            Load({ class = "WARRIOR", party = { "Bob" } })
            Give("player", "Battle Shout")
            assert.is_nil((Evaluate()))
            assert.is_false(Aura("party1"))
            assert.is_true(Aura("player"))
            assert.is_nil(w.reads.party1)
        end)

        it("does not register the global aura event in a raid", function()
            Load({ class = "WARRIOR", raid = { "Me", "Bob" } })
            assert.is_false(GlobalAuras())
            assert.is_false(Aura("raid2"))
            assert.is_true(Aura("player"))
        end)
    end)

    describe("InitializeRebuff", function()
        it("resets saved values of the wrong type and leaves good ones unchanged", function()
            Load({ class = "PRIEST" })
            local bad = { enabled = "yes", hideResting = 1, lead = "soon" }
            addon.InitializeRebuff(bad)
            assert.same({ enabled = true, hideResting = true, lead = 120 }, bad)
            local good = { enabled = false, hideResting = false, lead = 30 }
            addon.InitializeRebuff(good)
            assert.same({ enabled = false, hideResting = false, lead = 30 }, good)
        end)

        it("registers its events in order", function()
            Load({ class = "PRIEST" })
            -- The three aura registrations are the player and party unit frames.
            assert.same({ "UNIT_AURA", "UNIT_AURA", "UNIT_AURA", "GROUP_ROSTER_UPDATE", "SPELLS_CHANGED",
                "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_UPDATE_RESTING",
                "UNIT_SPELLCAST_SENT", "UI_ERROR_MESSAGE" }, events.registered)
        end)

        it("still starts on a client that raises an error for an unknown event", function()
            Load({ class = "PRIEST", unknown = "ADDON_RESTRICTION_STATE_CHANGED" })
            assert.same({ "UNIT_AURA", "UNIT_AURA", "UNIT_AURA", "GROUP_ROSTER_UPDATE", "SPELLS_CHANGED",
                "PLAYER_UPDATE_RESTING", "UNIT_SPELLCAST_SENT", "UI_ERROR_MESSAGE" }, events.registered)
            Fire("SPELLS_CHANGED")
            timer.Flush()
            assert.equals(1, w.updates)
        end)

        it("listens for spell data only while a tracked name is missing", function()
            Load({ class = "PRIEST" })
            local owner = events.owner.SPELLS_CHANGED
            assert.is_nil(owner.registered.SPELL_DATA_LOAD_RESULT)
            local loaded = false
            _G.C_Spell.GetSpellName = function(id) return (loaded or id ~= 588) and SPELLS[id] or nil end
            Fire("SPELLS_CHANGED")
            timer.Flush()
            assert.is_true(owner.registered.SPELL_DATA_LOAD_RESULT)
            Give("player", "Power Word: Fortitude")
            assert.is_nil((Evaluate()))
            local before = w.updates
            Fire("SPELL_DATA_LOAD_RESULT", 1) -- some other addon's spell
            timer.Flush()
            assert.equals(before, w.updates)
            loaded = true
            Fire("SPELL_DATA_LOAD_RESULT", 588)
            timer.Flush()
            assert.equals(before + 1, w.updates)
            assert.is_nil(owner.registered.SPELL_DATA_LOAD_RESULT)
            assert.equals("Inner Fire missing", (Evaluate()))
        end)

        it("hides and rereads the auras when the restriction changes", function()
            Load({ class = "PRIEST" })
            Give("player", "Power Word: Fortitude")
            Give("player", "Inner Fire")
            assert.is_nil((Evaluate()))
            local dismissed = {}
            addon.Banner.Dismiss = function(key) dismissed[#dismissed + 1] = key end
            w.units.player.auras["Inner Fire"] = nil
            Fire("ADDON_RESTRICTION_STATE_CHANGED")
            assert.same({ "rebuff" }, dismissed)
            local before = w.updates
            timer.Flush()
            assert.equals(before + 1, w.updates)
            assert.equals("Inner Fire missing", (Evaluate()))
        end)

        it("registers nothing for a class without tracked buffs", function()
            Load({ class = "ROGUE" })
            assert.is_false(addon.Rebuff.HasBuffs())
            assert.same({}, events.registered)
            assert.is_nil(addon.InitializeRebuff({})) -- not "unsupported": the client is fine
        end)

        for _, missing in ipairs({ "C_Spell", "C_UnitAuras" }) do
            it("is unsupported and registers nothing without " .. missing, function()
                Load({ class = "ROGUE" }) -- registers nothing itself
                addon.PlayerClass = "PRIEST"
                _G[missing] = nil
                local store = {}
                assert.equals("unsupported", addon.InitializeRebuff(store))
                assert.same({ enabled = true, hideResting = true, lead = 120 }, store)
                assert.is_false(addon.Rebuff.HasBuffs())
                assert.same({}, events.registered)
            end)
        end
    end)

    describe("group changes", function()
        it("scans raid members, listing yourself once", function()
            Load({ class = "PRIEST", raid = { "Me", "Bob" } })
            assert.is_true(GlobalAuras())
            Give("player", "Power Word: Fortitude")
            Give("player", "Inner Fire")
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
            assert.is_nil(w.reads.raid1)
            assert.is_true(Aura("raid2"))
        end)

        it("rebuilds the group once after a burst of roster events", function()
            Load({ class = "PRIEST" })
            Give("player", "Power Word: Fortitude")
            Give("player", "Inner Fire")
            assert.is_nil((Evaluate()))
            w.units.party1 = Unit("Bob")
            Fire("GROUP_ROSTER_UPDATE")
            Fire("GROUP_ROSTER_UPDATE")
            assert.equals(1, timer.pending())
            timer.Flush()
            assert.equals(1, w.updates)
            assert.equals("Power Word: Fortitude missing on Bob", (Evaluate()))
        end)

        it("forgets the cache while combat stops aura tracking", function()
            Load({ class = "WARRIOR" })
            Give("player", "Battle Shout")
            assert.is_nil((Evaluate()))
            w.combat = true
            w.options.track()
            w.units.player.auras = {}
            assert.is_false(Aura("player"))
            w.combat = false
            w.options.track()
            assert.equals("Battle Shout missing", (Evaluate()))
        end)
    end)

    describe("secret values", function()
        before_each(function()
            Load({ class = "PRIEST", party = { "Bob" } })
            Give("player", "Power Word: Fortitude")
            Give("party1", "Power Word: Fortitude")
        end)

        -- Inner Fire is missing, so a reminder would show if nothing were secret.
        local function AssertSilent()
            local text, icon, delay = Evaluate()
            assert.is_nil(text)
            assert.is_nil(icon)
            assert.is_nil(delay)
        end

        it("gives no reminder while the client hides auras", function()
            w.hidden = true
            AssertSilent()
            assert.is_nil(w.reads.player)
        end)

        it("gives no reminder for a secret aura", function()
            w.units.party1.auras["Power Word: Fortitude"] = SECRET
            AssertSilent()
        end)

        it("gives no reminder for a secret expiration", function()
            w.units.party1.auras["Power Word: Fortitude"].expirationTime = SECRET
            AssertSilent()
        end)

        it("leaves out a secret member name", function()
            Give("player", "Inner Fire")
            w.units.party1.auras = {}
            w.units.party1.name = SECRET
            assert.equals("Power Word: Fortitude missing", (Evaluate()))
        end)
    end)

    describe("click action", function()
        local EXTRA = { [7302] = "Ice Armor", [6117] = "Mage Armor", [25782] = "Greater Blessing of Might" }
        local function Action() return (select(4, Evaluate())) end
        local function Start(opts)
            Load(opts)
            _G.UnitGUID = function(u) return w.units[u].guid or "guid-" .. w.units[u].name end
        end

        before_each(function() for id, name in pairs(EXTRA) do SPELLS[id] = name end end)
        after_each(function() for id in pairs(EXTRA) do SPELLS[id] = nil end end)

        it("casts the single-target spell by name on the unit named", function()
            Start({ class = "PRIEST", party = { "Bob" } })
            assert.same({ type = "spell", spell = "Power Word: Fortitude", unit = "player",
                label = "cast Power Word: Fortitude on yourself" }, Action())
            Give("player", "Prayer of Fortitude")
            Aura("player")
            assert.same({ type = "spell", spell = "Power Word: Fortitude", unit = "party1", guid = "guid-Bob",
                label = "cast Power Word: Fortitude on Bob" }, Action())
        end)

        it("casts the group spell when it is the only one known", function()
            Start({ class = "PRIEST", known = { [21562] = true } })
            assert.equals("Prayer of Fortitude", Action().spell)
        end)

        it("has none for a member whose GUID is hidden or missing", function()
            Start({ class = "PRIEST", party = { "Bob" }, known = { [1243] = true } })
            Give("player", "Power Word: Fortitude")
            w.units.party1.guid = SECRET
            local text, _, _, action = Evaluate()
            assert.equals("Power Word: Fortitude missing on Bob", text)
            assert.is_nil(action)
            _G.UnitGUID = nil
            assert.is_nil(Action())
        end)

        it("leaves a hidden name out of the label", function()
            Start({ class = "PRIEST", party = { "Bob" }, known = { [1243] = true } })
            Give("player", "Power Word: Fortitude")
            w.units.party1.guid, w.units.party1.name = "guid", SECRET
            assert.equals("cast Power Word: Fortitude on a group member", Action().label)
        end)

        it("casts the mage armor last seen, else the last known", function()
            Start({ class = "MAGE", known = { [168] = true, [7302] = true } })
            assert.equals("Ice Armor", Action().spell)
            Give("player", "Frost Armor")
            Aura("player")
            assert.is_nil(Action())
            w.units.player.auras = {}
            Aura("player")
            assert.equals("Frost Armor", Action().spell)
        end)

        it("never casts a version the player doesn't know", function()
            Start({ class = "MAGE", known = { [168] = true } })
            Give("player", "Mage Armor")
            Evaluate()
            w.units.player.auras = {}
            Aura("player")
            assert.equals("Frost Armor", Action().spell)
        end)

        it("recasts the blessing version that is expiring", function()
            Start({ class = "PALADIN", party = { "Bob" }, lead = 120 })
            Give("party1", "Greater Blessing of Might", 60)
            Give("player", "Blessing of Might", 90)
            local action = Action()
            assert.equals("Greater Blessing of Might", action.spell)
            assert.equals("party1", action.unit)
            w.units.party1.auras = {}
            Aura("party1")
            action = Action()
            assert.equals("Blessing of Might", action.spell)
            assert.equals("player", action.unit)
        end)

        it("follows the roster", function()
            Start({ class = "PRIEST", party = { "Bob" }, known = { [1243] = true } })
            Give("player", "Power Word: Fortitude")
            assert.equals("guid-Bob", Action().guid)
            w.units.party1 = Unit("Eve")
            Fire("GROUP_ROSTER_UPDATE")
            timer.Flush()
            assert.equals("guid-Eve", Action().guid)
        end)
    end)
end)
