-- Unit specs for the spell list and the macro sync in MouseoverMacros.lua, run with:
-- busted spec/mouseovermacros_spec.lua

local helpers = require("helpers")

local SEF = "Storm, Earth, and Fire"

-- A spellbook holding the spells named in book.
local function StubSpellbook(book)
    _G.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 } }
    _G.C_SpellBook = {
        GetNumSpellBookSkillLines = function() return 1 end,
        GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #book } end,
        GetSpellBookItemInfo = function(slot) return { itemType = 1, name = book[slot] } end,
    }
end

-- The macro API is stubbed empty: only what add and remove do to the list is checked.
describe("MouseoverMacros list", function()
    local restore, addon, mo

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "strtrim", "C_Spell", "C_SpellBook", "Enum",
            "InCombatLockdown", "GetNumMacros", "GetMacroIndexByName", "CreateMacro", "GetMacroInfo" })
        _G.CreateFrame = helpers.FakeUI().CreateFrame
        _G.strtrim = helpers.Strtrim
        _G.C_Spell = { GetSpellInfo = function() return {} end }
        StubSpellbook({ SEF, "Renew", "Smite" })
        _G.InCombatLockdown = function() return false end
        _G.GetNumMacros = function() return 0, 0 end
        _G.GetMacroIndexByName = function() return 0 end
        _G.CreateMacro = function() end
        addon = helpers.FakeAddon({ PlayerClass = "MONK" })
        assert(loadfile("MouseoverMacros.lua"))("EspiUtils", addon)
        addon.InitMouseover({})
        mo = addon.Mouseover
    end)
    after_each(function() restore() end)

    local function Names()
        local names = {}
        for _, e in ipairs(mo.GetList()) do names[#names + 1] = e.name end
        return names
    end

    it("adds comma-separated spells one by one", function()
        mo.Add("add", "Renew, Smite")
        assert.same({ "Renew", "Smite" }, Names())
    end)

    it("keeps a spell whose own name has commas whole", function()
        mo.Add("harm", SEF:lower())
        assert.same({ SEF }, Names())
        assert.equal("harm", mo.GetList()[1].kind)
    end)

    it("removes a spell whose own name has commas", function()
        mo.Add("add", SEF)
        mo.Add("add", "Renew")
        mo.Remove(SEF)
        assert.same({ "Renew" }, Names())
    end)
end)

-- The macro API is a model of the game's two lists: account macros take indexes 1 to 120,
-- character macros start at 121, and deleting one shifts the later ones in its range down.
describe("MouseoverMacros sync", function()
    local CHARACTER_BASE = 120
    local restore, addon, mo, account, character, events, inCombat

    local function Body(spell, cond)
        return ("#showtooltip %s\n/cast [@mouseover,%s,nodead][] %s"):format(spell, cond or "help", spell)
    end

    local function Locate(index)
        if index > CHARACTER_BASE then return character, index - CHARACTER_BASE end
        return account, index
    end

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "strtrim", "C_Spell", "C_SpellBook", "Enum",
            "Constants", "InCombatLockdown", "geterrorhandler", "GetNumMacros", "GetMacroIndexByName",
            "GetMacroInfo", "GetMacroBody", "CreateMacro", "EditMacro", "DeleteMacro" })
        account, character, events, inCombat = {}, {}, helpers.FakeEvents(), false
        _G.CreateFrame = events.CreateFrame
        _G.strtrim = helpers.Strtrim
        _G.Constants = nil
        local book = { "Healing Touch", "Healing Wave", "Mend Pet", "Mind Pet", "Regrowth",
            "Rejuvenation", "Renew", "Smite" }
        -- Only exact spellbook names are known spells.
        _G.C_Spell = { GetSpellInfo = function(spell)
            for _, name in ipairs(book) do
                if name == spell then return {} end
            end
        end }
        StubSpellbook(book)
        _G.InCombatLockdown = function() return inCombat end
        _G.geterrorhandler = function() return error end
        _G.GetNumMacros = function() return #account, #character end
        _G.GetMacroIndexByName = function(name)
            for i, m in ipairs(account) do
                if m.name == name then return i end
            end
            for i, m in ipairs(character) do
                if m.name == name then return CHARACTER_BASE + i end
            end
            return 0
        end
        _G.GetMacroInfo = function(index)
            local list, i = Locate(index)
            local m = list[i]
            if m then return m.name, m.icon, m.body end
        end
        _G.GetMacroBody = function(index)
            local list, i = Locate(index)
            return list[i] and list[i].body
        end
        _G.CreateMacro = function(name, icon, body, perCharacter)
            local list = perCharacter and character or account
            assert(#list < (perCharacter and 18 or CHARACTER_BASE), "macro slots full")
            list[#list + 1] = { name = name, icon = icon, body = body }
        end
        _G.EditMacro = function(index, name, icon, body)
            local list, i = Locate(index)
            local m = assert(list[i], "no macro at index")
            m.name, m.icon, m.body = name or m.name, icon or m.icon, body or m.body
        end
        _G.DeleteMacro = function(index)
            local list, i = Locate(index)
            assert(list[i], "no macro at index")
            table.remove(list, i)
        end
        addon = helpers.FakeAddon({ PlayerClass = "PRIEST" })
        assert(loadfile("MouseoverMacros.lua"))("EspiUtils", addon)
    end)
    after_each(function() restore() end)

    -- Loads the module with these spells (kind help) already saved.
    local function Start(...)
        local list = {}
        for _, name in ipairs({ ... }) do list[#list + 1] = { name = name, kind = "help" } end
        addon.InitMouseover({ spells = { PRIEST = list } })
        mo = addon.Mouseover
    end

    local function Macro(list, name, body)
        list[#list + 1] = { name = name, body = body }
    end

    local function Names(list)
        local names = {}
        for _, m in ipairs(list) do names[#names + 1] = m.name end
        return names
    end

    local function Said(text)
        for _, message in ipairs(addon.messages) do
            if message == text then return true end
        end
        return false
    end

    describe("apply", function()
        it("creates a character macro for each spell", function()
            Start("Renew", "Smite")
            mo.SetKind("Smite", "harm")
            assert.same({ "MO Renew", "MO Smite" }, Names(character))
            assert.equal(Body("Renew"), character[1].body)
            assert.equal(Body("Smite", "harm"), character[2].body)
            assert.same({}, account)
            assert.same({ "macros synced: 2 created, 0 updated, 0 removed" }, addon.messages)
        end)

        it("changes nothing on a second sync", function()
            Start("Renew")
            mo.Sync()
            addon.messages = {}
            mo.Sync()
            assert.same({ "MO Renew" }, Names(character))
            assert.same({ "macros up to date" }, addon.messages)
        end)

        it("updates a macro whose body differs", function()
            Start("Renew")
            Macro(character, "MO Renew", Body("Renew", "harm"))
            mo.Sync()
            assert.equal(Body("Renew"), character[1].body)
            assert.same({ "macros synced: 0 created, 1 updated, 0 removed" }, addon.messages)
        end)

        it("skips a name an account macro holds", function()
            Start("Renew", "Smite")
            Macro(account, "MO Renew", "/dance")
            mo.Sync()
            assert.same({ { name = "MO Renew", body = "/dance" } }, account)
            assert.same({ "MO Smite" }, Names(character))
            assert.is_true(Said("account macro already named MO Renew, skipped: Renew"))
        end)

        it("skips new spells when character slots are full, but still updates", function()
            Start("Renew", "Smite")
            Macro(character, "MO Smite", "old")
            for i = 2, 18 do Macro(character, "Mine " .. i, "/dance") end
            mo.Sync()
            assert.equal(18, #character)
            assert.equal(Body("Smite"), character[1].body)
            assert.is_true(Said("character macro slots full, skipped: Renew"))
        end)

        it("fills only the last free slot", function()
            Start("Renew", "Smite")
            for i = 1, 17 do Macro(character, "Mine " .. i, "/dance") end
            mo.Sync()
            assert.equal("MO Renew", character[18].name)
            assert.is_true(Said("character macro slots full, skipped: Smite"))
        end)

        it("reuses a slot freed by pruning", function()
            Start("Renew")
            for i = 1, 17 do Macro(character, "Mine " .. i, "/dance") end
            Macro(character, "MO Smite", Body("Smite"))
            mo.Sync()
            assert.equal(18, #character)
            assert.equal("MO Renew", character[18].name)
            assert.same({ "macros synced: 1 created, 0 updated, 1 removed" }, addon.messages)
        end)

        it("waits for combat to end before touching macros", function()
            Start()
            Macro(character, "MO Smite", Body("Smite"))
            inCombat = true
            mo.Sync()
            assert.same({ "MO Smite" }, Names(character))
            inCombat = false
            events.Fire("PLAYER_REGEN_ENABLED")
            assert.same({}, character)
        end)
    end)

    describe("prune", function()
        it("deletes adjacent stale macros and keeps the ones between as indexes shift", function()
            Start("Renew")
            Macro(account, "Account", "/dance")
            Macro(character, "MO Smite", Body("Smite", "harm"))
            Macro(character, "MO Regrowth", Body("Regrowth"))
            Macro(character, "Mine", "/dance")
            Macro(character, "MO Renew", Body("Renew"))
            Macro(character, "MO Mend Pet", Body("Mend Pet"))
            Macro(character, "Last", "/sit")
            mo.Sync()
            assert.same({ "Mine", "MO Renew", "Last" }, Names(character))
            assert.same({ "Account" }, Names(account))
            assert.same({ "macros synced: 0 created, 0 updated, 3 removed" }, addon.messages)
        end)

        it("deletes the macro of a removed spell", function()
            Start("Renew", "Smite")
            mo.Sync()
            mo.Remove("Renew")
            assert.same({ "MO Smite" }, Names(character))
        end)

        it("never deletes hand-made macros that start with MO", function()
            Start()
            local made = {
                { name = "MO mine", body = "/cast Smite" },
                { name = "MO other spell", body = "#showtooltip Renew\n/cast [@mouseover,help,nodead][] Smite" },
                { name = "MO extra line", body = Body("Smite") .. "\n/say hi" },
                { name = "MO focus", body = "#showtooltip Smite\n/cast [@focus,help,nodead][] Smite" },
                { name = "MO dead", body = Body("Smite", "dead") },
                { name = "MO no tooltip", body = "/cast [@mouseover,help,nodead][] Smite" },
                { name = "MO empty", body = "" },
                { name = "Smite", body = Body("Smite") }, -- generated body, but not an "MO " name
            }
            for _, m in ipairs(made) do Macro(character, m.name, m.body) end
            mo.Sync()
            assert.same(made, character)
            assert.same({ "macros up to date" }, addon.messages)
        end)

        it("keeps a renamed copy of a listed spell's macro until the spell is removed", function()
            Start("Renew")
            Macro(character, "MO mine", Body("Renew"))
            mo.Sync()
            assert.same({ "MO mine", "MO Renew" }, Names(character))
            mo.Remove("Renew")
            assert.same({}, Names(character))
        end)

        it("never deletes an account macro, even one in the generated format", function()
            Start()
            Macro(account, "MO Smite", Body("Smite"))
            mo.Sync()
            assert.same({ "MO Smite" }, Names(account))
        end)
    end)

    describe("long names", function()
        local E = "\195\169" -- e with an acute accent, 2 bytes

        it("cuts at 16 bytes", function()
            Start("Abcdefghijklmnop")
            mo.Sync()
            assert.same({ "MO Abcdefghijklm" }, Names(character))
            assert.equal(Body("Abcdefghijklmnop"), character[1].body)
        end)

        it("drops a 2-byte character that would be split", function()
            Start("Abcdefghijkl" .. E .. "z")
            mo.Sync()
            assert.same({ "MO Abcdefghijkl" }, Names(character))
        end)

        it("keeps a 2-byte character that ends on byte 16", function()
            Start("Abcdefghijk" .. E .. "z")
            mo.Sync()
            assert.same({ "MO Abcdefghijk" .. E }, Names(character))
        end)

        it("drops a 3-byte character cut after its second byte", function()
            local han = "\231\156\159"
            Start("A" .. han:rep(5))
            mo.Sync()
            -- 3 + 1 + 4 * 3 = 16 bytes fit exactly.
            assert.same({ "MO A" .. han:rep(4) }, Names(character))
            character = {}
            mo.Remove("A" .. han:rep(5))
            mo.Add("add", "AB" .. han:rep(5))
            assert.same({ "MO AB" .. han:rep(3) }, Names(character))
        end)

        it("finds the cut macro again and prunes it once removed", function()
            Start("Abcdefghijkl" .. E)
            mo.Sync()
            mo.Sync()
            assert.equal(1, #character)
            mo.Remove("Abcdefghijkl" .. E)
            assert.same({}, character)
        end)

        it("refuses a spell whose cut name matches another's", function()
            Start("Abcdefghijklm one")
            mo.Add("add", "Abcdefghijklm two")
            assert.equal(1, #mo.GetList())
            assert.is_true(Said("Abcdefghijklm two: macro name same as Abcdefghijklm one after truncation, skipped"))
        end)
    end)

    describe("spell names", function()
        before_each(function() Start() end)

        local function Added(text)
            mo.Add("add", text)
            assert.equal(1, #mo.GetList())
            return mo.GetList()[1].name
        end

        it("fixes the case of an exact name", function()
            assert.equal("Renew", Added("RENEW"))
        end)

        it("completes a unique prefix", function()
            assert.equal("Rejuvenation", Added("reju"))
            assert.is_true(Said("corrected 'reju' -> 'Rejuvenation'"))
            assert.same({ "MO Rejuvenation" }, Names(character))
        end)

        it("completes a unique substring", function()
            assert.equal("Healing Touch", Added("touch"))
        end)

        it("keeps an ambiguous prefix as typed and lists the matches", function()
            assert.equal("healing", Added("healing"))
            assert.is_true(Said("healing: matches Healing Touch, Healing Wave (using as typed)"))
        end)

        it("keeps an ambiguous substring as typed and lists the matches", function()
            assert.equal("pet", Added("pet"))
            assert.is_true(Said("pet: matches Mend Pet, Mind Pet (using as typed)"))
        end)

        it("fixes one typo in a short name", function()
            assert.equal("Smite", Added("Smitr"))
        end)

        it("fixes two typos in a long name", function()
            assert.equal("Rejuvenation", Added("Rejuvinasion"))
        end)

        it("leaves three typos alone", function()
            assert.equal("Rajuvinasion", Added("Rajuvinasion"))
        end)

        it("does not fuzz names under 4 letters", function()
            assert.equal("Smt", Added("Smt"))
        end)

        it("does not pick between two equally close names", function()
            assert.equal("Mand Pet", Added("Mand Pet"))
            assert.is_true(Said("Mand Pet: not in your spellbook (other spec?), saved anyway"))
        end)
    end)
end)
