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

local CHARACTER_BASE = 120

-- The globals StubMacroAPI installs.
local MACRO_GLOBALS = { "GetNumMacros", "GetMacroIndexByName", "GetMacroInfo", "GetMacroBody", "CreateMacro",
    "EditMacro", "DeleteMacro" }

-- A model of the game's macro API over two lists. lists() returns them, account then character,
-- so a spec can replace one. Account
-- macros take indexes 1 to 120, character macros start at 121, and deleting one shifts the later
-- ones in its range down.
local function StubMacroAPI(lists)
    local function Locate(index)
        local account, character = lists()
        if index > CHARACTER_BASE then return character, index - CHARACTER_BASE end
        return account, index
    end

    _G.GetNumMacros = function()
        local account, character = lists()
        return #account, #character
    end
    _G.GetMacroIndexByName = function(name)
        local account, character = lists()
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
        local account, character = lists()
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
end

local function SaveGlobals(names)
    for _, name in ipairs(MACRO_GLOBALS) do names[#names + 1] = name end
    names[#names + 1] = "MacroFrame"
    return helpers.SaveGlobals(names)
end

-- The macro lists start empty: only what add and remove do to the spell list is checked.
describe("MouseoverMacros list", function()
    local restore, addon, mo

    before_each(function()
        restore = SaveGlobals({ "CreateFrame", "strtrim", "C_Spell", "C_SpellBook", "Enum",
            "InCombatLockdown" })
        _G.CreateFrame = helpers.FakeUI().CreateFrame
        _G.strtrim = helpers.Strtrim
        _G.C_Spell = { GetSpellInfo = function() return {} end }
        StubSpellbook({ SEF, "Renew", "Smite" })
        _G.InCombatLockdown = function() return false end
        local account, character = {}, {}
        StubMacroAPI(function() return account, character end)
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

    it("runs its chat commands", function()
        local run = addon.HandleMouseoverCommand
        run("list", "")
        run("add", "Renew")
        run("harm", "Smite")
        run("list", "")
        run("del", "smite, Heal")
        run("add", "")
        assert.same({ "Renew" }, Names())
        assert.same({
            "empty. /espiutils mouseover add Spell One, Spell Two",
            "macros synced: 1 created, 0 updated, 0 removed",
            "macros synced: 1 created, 0 updated, 0 removed",
            "Renew (friendly)", "Smite (hostile)",
            "removed Smite", "not in list: Heal",
            "macros synced: 0 created, 0 updated, 1 removed",
            "usage: /espiutils mouseover add Spell One, Spell Two",
        }, addon.messages)
    end)

    describe("spell links", function()
        local function Link(id, name)
            return ("|cff71d5ff|Hspell:%d:0|h[%s]|h|r"):format(id, name)
        end
        before_each(function()
            local spellNames = { [1] = SEF, [2] = "Renew" }
            _G.C_Spell.GetSpellName = function(id) return spellNames[id] end
        end)

        it("adds a linked spell whose name has commas once", function()
            mo.Add("add", Link(1, SEF))
            assert.same({ SEF }, Names())
        end)

        it("adds several links and typed names in order", function()
            mo.Add("add", Link(2, "Renew") .. ", " .. Link(1, SEF) .. ", Smite")
            assert.same({ "Renew", SEF, "Smite" }, Names())
        end)

        it("tells links apart with no comma between them", function()
            mo.Add("add", Link(2, "Renew") .. Link(1, SEF) .. " " .. Link(2, "Renew"))
            assert.same({ "Renew", SEF }, Names())
        end)

        it("uses the link's text when the client can't name the spell", function()
            mo.Add("add", "|cnIQ4:|Hspell:99|h[Smite]|h|r")
            assert.same({ "Smite" }, Names())
        end)

        it("uses the link's text when the client can't look up spell names", function()
            for _, api in ipairs({ { GetSpellInfo = function() return {} end }, false }) do
                _G.C_Spell = api or nil
                mo.Add("add", "|cnIQ4:|Hspell:2|h[Smite]|h|r")
                assert.same({ "Smite" }, Names())
                mo.Remove("Smite")
            end
        end)

        it("removes a linked spell", function()
            mo.Add("add", SEF)
            mo.Remove(Link(1, SEF))
            assert.same({}, Names())
        end)
    end)

    it("switches the kind of a listed spell the spellbook lacks, without correcting it", function()
        StubSpellbook({ "Healing Touch" })
        mo.GetList()[1] = { name = "Heal", kind = "help" }
        mo.Add("harm", "heal")
        assert.same({ { name = "Heal", kind = "harm" } }, mo.GetList())
    end)

    it("removes a spell whose own name has commas", function()
        mo.Add("add", SEF)
        mo.Add("add", "Renew")
        mo.Remove(SEF)
        assert.same({ "Renew" }, Names())
    end)

    it("keeps a name with commas whole among other typed names", function()
        StubSpellbook({ "Renew", SEF, "Smite" })
        mo.Add("add", "Renew, storm, earth, and fire , Smite")
        assert.same({ "Renew", SEF, "Smite" }, Names())
        mo.Remove("Smite, " .. SEF)
        assert.same({ "Renew" }, Names())
    end)
end)

describe("MouseoverMacros sync", function()
    local restore, addon, mo, account, character, events, inCombat

    local function Body(spell, cond)
        return ("#showtooltip %s\n/cast [@mouseover,%s,nodead][] %s"):format(spell, cond or "help", spell)
    end

    before_each(function()
        restore = SaveGlobals({ "CreateFrame", "strtrim", "C_Spell", "C_SpellBook", "Enum",
            "Constants", "InCombatLockdown", "geterrorhandler" })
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
        StubMacroAPI(function() return account, character end)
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

        it("leaves a hand-made character macro with the name alone and says so", function()
            Start("Renew")
            Macro(character, "MO Renew", "/cast Renew\n/dance")
            mo.Sync()
            assert.equal("/cast Renew\n/dance", character[1].body)
            assert.equal(1, #character)
            assert.is_true(Said("your own macro is named MO Renew, skipped: Renew"))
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
            Macro(character, "MO Smite", Body("Smite", "harm"))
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

        it("waits for the macro window to close before touching macros", function()
            local shown, onHide, hooks = true, nil, 0
            _G.MacroFrame = {
                IsShown = function() return shown end,
                HookScript = function(_, event, handler)
                    assert.equal("OnHide", event)
                    onHide, hooks = handler, hooks + 1
                end,
            }
            Start()
            Macro(character, "MO Smite", Body("Smite"))
            mo.Sync()
            mo.Sync()
            assert.same({ "MO Smite" }, Names(character))
            assert.is_true(Said("the macro window is open, macros sync when you close it"))
            assert.equal(1, hooks)
            shown = false
            onHide()
            assert.same({}, character)
            -- Closing it again without a sync waiting changes nothing.
            Macro(character, "MO Smite", Body("Smite"))
            onHide()
            assert.same({ "MO Smite" }, Names(character))
        end)

        it("still waits for the macro window when combat ends first", function()
            local shown, onHide = true, nil
            _G.MacroFrame = { IsShown = function() return shown end, HookScript = function(_, _, fn) onHide = fn end }
            Start()
            Macro(character, "MO Smite", Body("Smite"))
            inCombat = true
            mo.Sync()
            inCombat = false
            events.Fire("PLAYER_REGEN_ENABLED")
            assert.same({ "MO Smite" }, Names(character))
            shown = false
            onHide()
            assert.same({}, character)
        end)
    end)

    describe("a client that lacks functions", function()
        for _, missing in ipairs(MACRO_GLOBALS) do
            it("is unsupported and leaves the saved list alone without " .. missing, function()
                _G[missing] = nil
                local saved = { spells = { PRIEST = { "Renew" } } }
                assert.equal("unsupported", addon.InitMouseover(saved))
                assert.same({ spells = { PRIEST = { "Renew" } } }, saved)
                assert.same({}, events.registered)
                events.Fire("PLAYER_LOGIN")
                assert.same({}, addon.messages)
            end)
        end

        it("starts without the spell functions and doesn't claim a spell is unknown", function()
            for _, api in ipairs({ {}, false }) do
                _G.C_Spell = api or nil
                assert.is_nil(addon.InitMouseover({}))
                addon.Mouseover.Add("add", "Fireblast")
                assert.equal("Fireblast", addon.Mouseover.GetList()[1].name)
                assert.is_false(Said("Fireblast: not in your spellbook (other spec?), saved anyway"))
            end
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

    describe("list and help commands", function()
        it("say when the list is empty", function()
            Start()
            addon.HandleMouseoverCommand("list", "")
            assert.is_true(Said("empty. /espiutils mouseover add Spell One, Spell Two"))
        end)

        it("list each spell with its kind", function()
            Start("Renew", "Smite")
            mo.GetList()[2].kind = "harm"
            addon.HandleMouseoverCommand("list", "")
            assert.same({ "Renew (friendly)", "Smite (hostile)" }, addon.messages)
        end)

        it("print the help for an unknown word", function()
            Start()
            addon.HandleMouseoverCommand("bogus", "")
            assert.is_true(Said("/espiutils mouseover list - show this class's list"))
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

    describe("damaged saved list", function()
        -- Loads list as this class's saved spells. It must stay the saved table.
        local function Load(list)
            local settings = { spells = { PRIEST = list } }
            addon.InitMouseover(settings)
            mo = addon.Mouseover
            assert.equal(list, settings.spells.PRIEST)
            assert.equal(list, mo.GetList())
            return list
        end

        it("turns a plain text entry into a friendly spell", function()
            assert.same({ { name = "Renew", kind = "help" }, { name = "Smite", kind = "harm" } },
                Load({ " Renew ", { name = "Smite", kind = "harm" } }))
            events.Fire("PLAYER_LOGIN")
            assert.same({ "MO Renew", "MO Smite" }, Names(character))
        end)

        it("drops entries without a usable name, and syncs the rest at login", function()
            assert.same({ { name = "Renew", kind = "help" } }, Load({
                { kind = "harm" }, { name = "", kind = "help" }, { name = " \t", kind = "help" },
                { name = 5, kind = "help" }, { name = {}, kind = "help" }, "", "  ", 7, true,
                { name = "Renew", kind = "help" },
            }))
            events.Fire("PLAYER_LOGIN")
            assert.same({ "MO Renew" }, Names(character))
        end)

        it("keeps the entries past a hole, in order", function()
            assert.same({ { name = "Renew", kind = "help" }, { name = "Smite", kind = "harm" },
                { name = "Regrowth", kind = "help" } },
                Load({ [1] = { name = "Renew", kind = "help" }, [40] = "Regrowth",
                    [7] = { name = "Smite", kind = "harm" } }))
        end)

        it("makes an unknown or missing kind friendly", function()
            assert.same({ { name = "Renew", kind = "help" }, { name = "Smite", kind = "help" },
                { name = "Regrowth", kind = "help" } },
                Load({ { name = "Renew", kind = "both" }, { name = "Smite" }, { name = "Regrowth", kind = {} } }))
        end)

        it("leaves a good list unchanged, with the same entries", function()
            local function Good()
                return { { name = "Smite", kind = "harm" }, { name = SEF, kind = "help" },
                    { name = "Renew", kind = "help", extra = 1 } }
            end
            local list = Good()
            local first, second, third = list[1], list[2], list[3]
            assert.same(Good(), Load(list))
            assert.equal(first, list[1])
            assert.equal(second, list[2])
            assert.equal(third, list[3])
        end)

        it("leaves the other classes' lists alone", function()
            local settings = { spells = { PRIEST = {}, MAGE = { "Polymorph", { kind = "harm" } } } }
            addon.InitMouseover(settings)
            assert.same({ "Polymorph", { kind = "harm" } }, settings.spells.MAGE)
        end)
    end)

    describe("events", function()
        it("syncs the macros at login", function()
            Start("Renew")
            assert.same({}, character)
            events.Fire("PLAYER_LOGIN")
            assert.same({ "MO Renew" }, Names(character))
            assert.same({ "macros synced: 1 created, 0 updated, 0 removed" }, addon.messages)
        end)

        it("says nothing at login when the macros are up to date", function()
            Start("Renew")
            Macro(character, "MO Renew", Body("Renew"))
            events.Fire("PLAYER_LOGIN")
            assert.same({}, addon.messages)
        end)

        for _, event in ipairs({ "SPELLS_CHANGED", "PLAYER_SPECIALIZATION_CHANGED" }) do
            it("scans the spellbook again after " .. event, function()
                Start()
                StubSpellbook({ "Renew" })
                assert.equal("Renew", mo.GetSpellbook()[1].name)
                StubSpellbook({ "Smite" })
                assert.equal("Renew", mo.GetSpellbook()[1].name) -- cached
                events.Fire(event)
                assert.equal("Smite", mo.GetSpellbook()[1].name)
            end)
        end
    end)

    describe("spellbook", function()
        local function Item(name, extra)
            local item = { itemType = 1, name = name, iconID = #name }
            for k, v in pairs(extra or {}) do item[k] = v end
            return item
        end

        -- One entry of lines per skill line: its items, and offSpecID for another spec's.
        local function StubLines(lines)
            local items, info = {}, {}
            for i, line in ipairs(lines) do
                info[i] = { itemIndexOffset = #items, numSpellBookItems = #line, offSpecID = line.offSpecID }
                for _, item in ipairs(line) do items[#items + 1] = item end
            end
            _G.C_SpellBook = {
                GetNumSpellBookSkillLines = function() return #info end,
                GetSpellBookSkillLineInfo = function(i) return info[i] end,
                GetSpellBookItemInfo = function(slot) return items[slot] end,
            }
        end

        it("lists this spec's castable spells once each, sorted", function()
            StubLines({
                { Item("Smite"), Item("Passive", { isPassive = true }), Item("Off", { isOffSpec = true }),
                    Item("Flyout", { itemType = 4 }), Item("Renew") },
                { Item("Shadow Word", {}), offSpecID = 258 },
                { Item("Renew"), Item("Heal") },
            })
            Start()
            assert.same({
                { name = "Heal", lower = "heal", icon = 4 },
                { name = "Renew", lower = "renew", icon = 5 },
                { name = "Smite", lower = "smite", icon = 5 },
            }, mo.GetSpellbook())
        end)

        it("is empty without the spellbook API", function()
            _G.C_SpellBook = nil
            Start()
            assert.same({}, mo.GetSpellbook())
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
