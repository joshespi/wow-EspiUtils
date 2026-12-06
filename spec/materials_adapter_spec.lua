-- Specs for the WoW-facing side of Materials.lua: how BuildSource builds the src table for
-- MaterialsCore from the live API. Run with: busted spec/materials_adapter_spec.lua
-- The WoW APIs are stubbed; the owned, itemName, reagents, recipeName and profession members
-- of the src table returned by Materials.BuildSource are called directly.

local helpers = require("helpers")

local GLOBALS = { "C_TradeSkillUI", "C_Item", "C_Timer", "CreateFrame", "Enum", "ProfessionsFrame",
    "InCombatLockdown" }

local MODIFYING, FINISHING, BASIC = 2, 3, 1
local BOLT, THREAD, DUST = 10, 20, 30

local restore

-- opts: slots (reagentSlotSchematics of recipe 1), info (GetRecipeInfo(1) result), noSchematic,
-- names (itemID -> name), counts (itemID -> count), profession (a function or a professionID),
-- settings (overrides for the materials db)
-- Returns the addon, the settings table, and a record of what the stubs and core saw.
local function Setup(opts)
    opts = opts or {}
    local seen = { countCalls = {}, requested = {} }
    local names, counts = opts.names or {}, opts.counts or {}

    _G.Enum = { CraftingReagentType = { Modifying = MODIFYING, Finishing = FINISHING } }
    _G.ProfessionsFrame = nil
    _G.InCombatLockdown = function() return false end
    _G.C_Timer = { After = function() end }
    _G.C_Item = {
        GetItemNameByID = function(id) return names[id] end,
        RequestLoadItemDataByID = function(id) seen.requested[#seen.requested + 1] = id end,
        GetItemCount = function(id, ...)
            seen.countCalls[#seen.countCalls + 1] = { id = id, ... }
            return counts[id]
        end,
    }
    _G.C_TradeSkillUI = {
        GetAllRecipeIDs = function() return {} end,
        GetRecipeInfo = function(id)
            if id == 1 then return opts.info end
            return { name = "Recipe " .. id, learned = true }
        end,
        GetRecipeSchematic = function(id)
            if id == 1 and not opts.noSchematic then
                return { outputItemID = 100, reagentSlotSchematics = opts.slots or {} }
            end
        end,
        GetBaseProfessionInfo = function()
            if type(opts.profession) == "function" then return opts.profession() end
            return { professionID = opts.profession }
        end,
    }
    _G.CreateFrame = function()
        local f = {}
        function f.SetScript() end
        function f.RegisterEvent() end
        function f.UnregisterAllEvents() end
        return f
    end

    local addon = helpers.FakeAddon()
    assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
    assert(loadfile("Materials.lua"))("EspiUtils", addon)

    local settings = { materials = {} }
    for k, v in pairs(opts.settings or {}) do settings.materials[k] = v end
    addon.InitializeMaterials(settings)
    return addon, settings, seen
end

local function Slot(id, qty, kind)
    return { reagents = { { itemID = id } }, quantityRequired = qty, reagentType = kind }
end

-- The src table for the addon's current settings and an empty recipe index.
local function Src(addon)
    return addon.Materials.BuildSource(addon.Materials.GetSettings(), {})
end

describe("Materials adapter", function()
    after_each(function()
        if restore then restore() end
        restore = nil
    end)

    local function Run(opts)
        restore = helpers.SaveGlobals(GLOBALS)
        return Setup(opts)
    end

    describe("Owned", function()
        it("counts a nil item count as 0", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) } })
            assert.equals(0, Src(addon).owned(BOLT))
        end)

        it("reports the count the API returns", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, counts = { [BOLT] = 5 } })
            assert.equals(5, Src(addon).owned(BOLT))
        end)

        it("passes countBank true as both the bank and reagent bank flags", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, settings = { countBank = true } })
            Src(addon).owned(BOLT)
            assert.is_true(#seen.countCalls > 0)
            for _, call in ipairs(seen.countCalls) do
                assert.same({ id = BOLT, true, false, true }, call)
            end
        end)

        it("passes countBank false as both the bank and reagent bank flags", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, settings = { countBank = false } })
            Src(addon).owned(BOLT)
            assert.is_true(#seen.countCalls > 0)
            for _, call in ipairs(seen.countCalls) do
                assert.same({ id = BOLT, false, false, false }, call)
            end
        end)
    end)

    describe("ItemName", function()
        it("uses the loaded name without requesting item data", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, names = { [BOLT] = "Bolt of Cloth" } })
            assert.equals("Bolt of Cloth", Src(addon).itemName(BOLT))
            assert.same({}, seen.requested)
        end)

        it("falls back to item:<id> and requests the item data when the name is not loaded", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) } })
            assert.equals("item:" .. BOLT, Src(addon).itemName(BOLT))
            assert.is_true(#seen.requested > 0)
            for _, id in ipairs(seen.requested) do assert.equals(BOLT, id) end
        end)
    end)

    describe("ReadReagents", function()
        it("leaves out modifying and finishing slots", function()
            local addon = Run({ slots = {
                Slot(BOLT, 2, BASIC),
                Slot(THREAD, 1, MODIFYING),
                Slot(DUST, 1, FINISHING),
            } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(BOLT, list[1].id)
        end)

        it("keeps slots with no reagentType", function()
            local addon = Run({ slots = { Slot(BOLT, 2, nil) } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(2, list[1].qty)
        end)

        it("drops slots with no item or a zero quantity", function()
            local addon = Run({ slots = {
                Slot(BOLT, 2, BASIC),
                { reagents = {}, quantityRequired = 3, reagentType = BASIC },
                { quantityRequired = 3, reagentType = BASIC },
                Slot(THREAD, 0, BASIC),
                { reagents = { { itemID = DUST } }, reagentType = BASIC },
            } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(BOLT, list[1].id)
        end)

        it("returns an empty list when every slot is dropped", function()
            local addon = Run({ slots = { Slot(THREAD, 1, MODIFYING), Slot(BOLT, 0, BASIC) } })
            assert.same({}, Src(addon).reagents(1))
        end)
    end)

    describe("BuildSource", function()
        it("returns nil when the recipe has no schematic", function()
            local addon = Run({ noSchematic = true })
            assert.is_nil(Src(addon).reagents(1))
        end)

        it("names the result after the recipe info", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = { name = "Bolt Stew" } })
            assert.equals("Bolt Stew", Src(addon).recipeName(1))
        end)

        it("returns no name when the recipe info has no name", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = {} })
            assert.is_nil(Src(addon).recipeName(1))
        end)

        it("returns no name when there is no recipe info", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = nil })
            assert.is_nil(Src(addon).recipeName(1))
        end)

        it("passes the current profession ID as src.profession", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, profession = 7 })
            assert.equals(7, Src(addon).profession)
        end)

        it("passes nil as src.profession when GetBaseProfessionInfo errors", function()
            local addon = Run({
                slots = { Slot(BOLT, 2, BASIC) },
                profession = function() error("no profession open") end,
            })
            assert.is_nil(Src(addon).profession)
        end)

        it("passes nil as src.profession when no profession info comes back", function()
            local addon = Run({
                slots = { Slot(BOLT, 2, BASIC) },
                profession = function() return nil end,
            })
            assert.is_nil(Src(addon).profession)
        end)
    end)
end)
