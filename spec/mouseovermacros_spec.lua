-- Unit specs for the spell list in MouseoverMacros.lua, run with: busted spec/mouseovermacros_spec.lua
-- The macro API is stubbed empty: only what add and remove do to the list is checked.

local helpers = require("helpers")

local SEF = "Storm, Earth, and Fire"

describe("MouseoverMacros list", function()
    local restore, addon, mo

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "strtrim", "C_Spell", "C_SpellBook", "Enum",
            "InCombatLockdown", "GetNumMacros", "GetMacroIndexByName", "CreateMacro", "GetMacroInfo" })
        _G.CreateFrame = helpers.FakeUI().CreateFrame
        _G.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
        _G.C_Spell = { GetSpellInfo = function() return {} end }
        _G.Enum = { SpellBookSpellBank = { Player = 0 }, SpellBookItemType = { Spell = 1 } }
        local book = { SEF, "Renew", "Smite" }
        _G.C_SpellBook = {
            GetNumSpellBookSkillLines = function() return 1 end,
            GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #book } end,
            GetSpellBookItemInfo = function(slot) return { itemType = 1, name = book[slot] } end,
        }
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
