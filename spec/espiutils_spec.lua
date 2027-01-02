local helpers = require "helpers"

local GLOBALS = { "CreateFrame", "C_AddOns", "IsAddOnLoaded", "GetAddOnMetadata", "UnitName", "CopyTable",
    "strtrim", "geterrorhandler", "xpcall", "SlashCmdList", "EspiUtilsDB", "EspiUtilsAccountDB",
    "EspiBagRulesDB", "MouseoverMacrosDB", "EspiUtils_OnCompartmentClick",
    "EspiUtils_OnCompartmentEnter", "EspiUtils_OnCompartmentLeave", "SLASH_ESPIUTILS1", "SLASH_ESPIUTILS2",
    "SLASH_ESPIUTILS_BAGS1", "SLASH_ESPIUTILS_BAGS2",
    "SLASH_ESPIUTILS_MO1", "SLASH_ESPIUTILS_MO2" }

local INIT_ORDER = { "general", "banner", "food", "timed", "custom", "rebuff", "bags", "quests", "materials",
    "mouseover", "boosh", "thanks", "minimap", "options" }

-- The modules that replaced a standalone addon.
local LEGACY = {
    { key = "bags", old = "EspiBagRules", db = "EspiBagRulesDB", title = "Bag Rules", account = true,
        data = { order = { 2, 1 }, nested = { on = true } } },
    { key = "mouseover", old = "MouseoverMacros", db = "MouseoverMacrosDB", title = "Mouseover Macros",
        account = true, data = { spells = { PRIEST = { { name = "Renew", kind = "help" } } } } },
}

local DeepCopy = helpers.CopyTable

describe("EspiUtils.lua", function()
    local restore, realXpcall
    local addon, frame, calls, ran, errors, enabled, failing, unsupported, onInit

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        realXpcall = _G.xpcall
        for _, name in ipairs(GLOBALS) do
            if name ~= "xpcall" then _G[name] = nil end
        end
        enabled, failing, unsupported, onInit = {}, {}, {}, {}
        _G.C_AddOns = {
            DoesAddOnExist = function() return true end,
            GetAddOnEnableState = function(name) return enabled[name] and 2 or 0 end,
            GetAddOnMetadata = function() return "9.8.7" end,
        }
        _G.UnitName = function() return "Tester" end
        _G.CopyTable = DeepCopy
        _G.strtrim = helpers.Strtrim
        _G.geterrorhandler = function()
            return function(err) errors[#errors + 1] = err end
        end
        _G.SlashCmdList = {}
    end)

    after_each(function() restore() end)

    local function Record(name)
        return function(...) calls[#calls + 1] = { name, ... } end
    end

    local function Init(name)
        return function(...)
            ran[#ran + 1] = { name = name, args = { ... }, count = select("#", ...) }
            if onInit[name] then onInit[name](...) end
            if failing[name] then error(name .. " broke") end
            if unsupported[name] then return "unsupported" end
        end
    end

    -- One login or /reload: a fresh addon namespace over the current saved globals.
    -- without: names to leave out of the namespace, as when their file failed to load.
    local function Load(event, without)
        calls, ran, errors = {}, {}, {}
        addon = helpers.FakeAddon({
            InitGeneral = Init("general"),
            Banner = { Init = Init("banner"), ToggleMove = Record("toggleMove"), ResetPosition = Record("bannerReset") },
            InitializeFood = Init("food"),
            InitializeTimedReminders = Init("timed"),
            InitializeCustomReminders = Init("custom"),
            InitializeRebuff = Init("rebuff"),
            InitBagRules = Init("bags"),
            InitializeQuestSort = Init("quests"),
            InitializeMaterials = Init("materials"),
            InitMouseover = Init("mouseover"),
            InitializeBewsh = Init("boosh"),
            InitializeThanks = Init("thanks"),
            InitMinimapButton = Init("minimap"),
            InitializeOptions = Init("options"),
            HandleFoodCommand = Record("food"),
            HandleRebuffCommand = Record("rebuff"),
            HandleTimedReminderCommand = Record("timed"),
            HandleCustomReminderCommand = Record("custom"),
            HandleBagsCommand = Record("bags"),
            HandleMouseoverCommand = Record("mouseover"),
            HandleQuestSortCommand = Record("quests"),
            HandleMaterialsCommand = Record("materials"),
            HandleBewshCommand = Record("boosh"),
            HandleThanksCommand = Record("thanks"),
            OpenOptions = Record("open"),
            RefreshOptions = Record("refresh"),
            Timed = { List = function()
                return { { command = "posture" }, { command = "water" }, { command = "standup" } }
            end },
            Bewsh = { Usage = "[test]" },
            MinimapButton = {
                ResetPosition = Record("minimapReset"),
                SetShown = Record("minimapShown"),
                GetSettings = function() return { hide = false } end,
            },
        })
        for _, name in ipairs(without or {}) do addon[name] = nil end
        local script, registered = nil, {}
        _G.CreateFrame = function()
            return {
                RegisterEvent = function(_, name) registered[name] = true end,
                UnregisterEvent = function(_, name) registered[name] = nil end,
                SetScript = function(self, _, fn)
                    frame, script = self, fn
                end,
            }
        end
        assert(loadfile("EspiUtils.lua"))("EspiUtils", addon)
        _G.CreateFrame = nil
        assert.is_true(registered.ADDON_LOADED)
        -- WoW's xpcall passes extra arguments on; plain Lua 5.1's drops them.
        _G.xpcall = function(fn, handler, ...)
            local args, n = { ... }, select("#", ...)
            local unpack = unpack or rawget(table, "unpack")
            return realXpcall(function() return fn(unpack(args, 1, n)) end, handler)
        end
        script(frame, "ADDON_LOADED", event or "EspiUtils")
        _G.xpcall = realXpcall
        return registered
    end

    local function RanNames()
        local names = {}
        for i, entry in ipairs(ran) do names[i] = entry.name end
        return names
    end

    local function Args(name)
        for _, entry in ipairs(ran) do
            if entry.name == name then return entry.args, entry.count end
        end
    end

    -- Runs a slash command and returns what it called and printed.
    local function Slash(list, message)
        calls = {}
        for i = #addon.messages, 1, -1 do addon.messages[i] = nil end
        _G.SlashCmdList[list](message)
        return calls, addon.messages
    end

    local function Store(module)
        if module.account then return _G.EspiUtilsAccountDB end
        return _G.EspiUtilsDB
    end

    describe("loading", function()
        it("ignores another addon's ADDON_LOADED", function()
            local registered = Load("SomeOtherAddon")
            assert.are.same({}, ran)
            assert.is_nil(_G.EspiUtilsDB)
            assert.is_nil(_G.EspiUtilsAccountDB)
            assert.is_true(registered.ADDON_LOADED)
        end)

        it("unregisters after its own ADDON_LOADED", function()
            local registered = Load()
            assert.is_nil(registered.ADDON_LOADED)
        end)

        it("runs every init in order with its saved table", function()
            Load()
            local settings, account = _G.EspiUtilsDB, _G.EspiUtilsAccountDB
            assert.are.same(INIT_ORDER, RanNames())
            assert.are.equal(account.general, Args("general")[1])
            assert.are.equal(account, Args("banner")[1])
            assert.are.equal(settings.food, Args("food")[1])
            assert.are.equal(settings.timedReminders, Args("timed")[1])
            assert.are.equal(account.customReminders, Args("custom")[1])
            assert.are.equal(settings.rebuff, Args("rebuff")[1])
            assert.are.equal(account.bags, Args("bags")[1])
            assert.are.equal(settings.questSort, Args("quests")[1])
            assert.are.equal(settings.materials, Args("materials")[1])
            assert.are.equal(account.mouseover, Args("mouseover")[1])
            assert.are.equal(account.bewsh, Args("boosh")[1])
            assert.are.equal(account.thanks, Args("thanks")[1])
            assert.are.equal(account.minimap, Args("minimap")[1])
            local _, count = Args("options")
            assert.are.equal(0, count)
            for _, module in ipairs(LEGACY) do
                assert.is_true(addon.ready[module.key])
                assert.is_nil(addon.offReason[module.key])
            end
            assert.are.same({}, addon.messages)
        end)

        -- Saved data is found by these names: changing one makes a player's settings look reset.
        it("gives every module the saved table it has always used", function()
            local expected = {
                { "food", "EspiUtilsDB", "food" },
                { "timed", "EspiUtilsDB", "timedReminders" },
                { "custom", "EspiUtilsAccountDB", "customReminders" },
                { "rebuff", "EspiUtilsDB", "rebuff" },
                { "bags", "EspiUtilsAccountDB", "bags" },
                { "quests", "EspiUtilsDB", "questSort" },
                { "materials", "EspiUtilsDB", "materials" },
                { "mouseover", "EspiUtilsAccountDB", "mouseover" },
                { "boosh", "EspiUtilsAccountDB", "bewsh" },
                { "thanks", "EspiUtilsAccountDB", "thanks" },
                { "minimap", "EspiUtilsAccountDB", "minimap" },
            }
            -- A marker in each saved table shows that init gets the saved one, not a new one.
            _G.EspiUtilsDB, _G.EspiUtilsAccountDB = { schema = 3 }, { schema = 1 }
            for _, row in ipairs(expected) do
                _G[row[2]][row[3]] = { marker = row[3] }
            end
            Load()
            for _, row in ipairs(expected) do
                local name, root, key = row[1], row[2], row[3]
                assert.are.equal(_G[root][key], Args(name)[1], name)
                assert.are.equal(key, Args(name)[1].marker, name)
            end
        end)

        it("leaves the removed Keep Bags Open module's saved data alone", function()
            local old = { schema = 3, keep = { enabled = true, want = { 0, 1 }, blocked = {} },
                migrated = { keep = true }, legacyReplaced = { keep = { enabled = false } },
                legacyDefaults = { keep = { enabled = true } } }
            _G.EspiUtilsDB = DeepCopy(old)
            Load()
            assert.are.same(INIT_ORDER, RanNames())
            for key, value in pairs(old) do assert.are.same(value, _G.EspiUtilsDB[key], key) end
            assert.are.same({}, addon.messages)
        end)

        it("replaces a module's saved value that isn't a table", function()
            _G.EspiUtilsAccountDB = { minimap = true }
            Load()
            assert.are.same({}, _G.EspiUtilsAccountDB.minimap)
            assert.are.equal(_G.EspiUtilsAccountDB.minimap, Args("minimap")[1])
        end)

        it("gives a fresh install the current schema", function()
            Load()
            assert.are.equal(3, _G.EspiUtilsDB.schema)
            assert.are.equal(1, _G.EspiUtilsAccountDB.schema)
            assert.are.same({ hideResting = true }, _G.EspiUtilsDB.food)
            assert.is_nil(_G.EspiUtilsAccountDB.banner)
        end)

        it("upgrades both saved tables before any init", function()
            _G.EspiUtilsDB = { lead = 30 }
            _G.EspiUtilsAccountDB = { tiles = { banner = { x = 1, y = 2 } } }
            local seen
            onInit.general = function()
                seen = { _G.EspiUtilsDB.schema, _G.EspiUtilsDB.food.lead, _G.EspiUtilsAccountDB.schema,
                    _G.EspiUtilsAccountDB.banner.x }
            end
            Load()
            assert.are.same({ 3, 30, 1, 1 }, seen)
        end)
    end)

    describe("character migrations", function()
        it("turns hideResting on for a character from before it defaulted on", function()
            _G.EspiUtilsDB = { enabled = false, hideResting = false, lead = 45 }
            Load()
            local db = _G.EspiUtilsDB
            assert.are.same({ enabled = false, hideResting = true, lead = 45 }, db.food)
            assert.is_nil(db.enabled)
            assert.is_nil(db.hideResting)
            assert.is_nil(db.lead)
            assert.are.equal(3, db.schema)
        end)

        it("keeps the hideResting of a character already carried over", function()
            _G.EspiUtilsDB = { hideResting = false, hideRestingMigrated = true }
            Load()
            assert.are.same({ hideResting = false }, _G.EspiUtilsDB.food)
            assert.is_nil(_G.EspiUtilsDB.hideRestingMigrated)
            assert.is_nil(_G.EspiUtilsDB.hideResting)
        end)

        it("drops the old food tile position and leaves other modules' tables", function()
            _G.EspiUtilsDB = { schema = 1, x = 10, y = -20, rebuff = { lead = 90 } }
            Load()
            assert.is_nil(_G.EspiUtilsDB.x)
            assert.is_nil(_G.EspiUtilsDB.y)
            assert.are.same({ lead = 90 }, _G.EspiUtilsDB.rebuff)
        end)

        it("moves food settings under food without overwriting what is there", function()
            _G.EspiUtilsDB = { schema = 2, enabled = true, hideResting = true, lead = 10,
                food = { enabled = false, lead = 200 } }
            Load()
            assert.are.same({ enabled = false, hideResting = true, lead = 200 }, _G.EspiUtilsDB.food)
            assert.is_nil(_G.EspiUtilsDB.enabled)
            assert.is_nil(_G.EspiUtilsDB.hideResting)
            assert.is_nil(_G.EspiUtilsDB.lead)
        end)

        it("replaces a food value that is not a table", function()
            _G.EspiUtilsDB = { schema = 2, food = "broken", lead = 15 }
            Load()
            assert.are.same({ lead = 15 }, _G.EspiUtilsDB.food)
        end)

        it("is safe to run twice", function()
            _G.EspiUtilsDB = { enabled = false, lead = 45, x = 1, y = 2 }
            Load()
            -- Changed by the player after the upgrade, then schema hand-edited back.
            _G.EspiUtilsDB.food.hideResting = false
            _G.EspiUtilsDB.schema = 0
            Load()
            local db = _G.EspiUtilsDB
            assert.are.same({ enabled = false, hideResting = false, lead = 45 }, db.food)
            assert.is_nil(db.hideResting)
            assert.is_nil(db.x)
            assert.are.equal(3, db.schema)
        end)

        it("does not run again on the next load", function()
            Load()
            _G.EspiUtilsDB.x, _G.EspiUtilsDB.lead = 5, 6
            Load()
            assert.are.equal(5, _G.EspiUtilsDB.x)
            assert.are.equal(6, _G.EspiUtilsDB.lead)
        end)
    end)

    describe("account migrations", function()
        it("moves tiles.banner to banner and drops tiles", function()
            _G.EspiUtilsAccountDB = { tiles = { banner = { x = 3, y = 4, scale = 1.5 }, food = { x = 9 } } }
            Load()
            assert.are.same({ x = 3, y = 4, scale = 1.5 }, _G.EspiUtilsAccountDB.banner)
            assert.is_nil(_G.EspiUtilsAccountDB.tiles)
            assert.are.equal(1, _G.EspiUtilsAccountDB.schema)
        end)

        it("prefers an existing banner over tiles.banner", function()
            _G.EspiUtilsAccountDB = { banner = { x = 7, y = 8 }, tiles = { banner = { x = 3, y = 4 } } }
            Load()
            assert.are.same({ x = 7, y = 8 }, _G.EspiUtilsAccountDB.banner)
            assert.is_nil(_G.EspiUtilsAccountDB.tiles)
        end)

        it("drops tiles that hold no banner position", function()
            for _, tiles in ipairs({ { food = { x = 1 } }, { banner = 5 }, "broken" }) do
                _G.EspiUtilsAccountDB = { tiles = tiles, banner = "broken" }
                Load()
                assert.is_nil(_G.EspiUtilsAccountDB.banner)
                assert.is_nil(_G.EspiUtilsAccountDB.tiles)
            end
        end)

        it("is safe to run twice", function()
            _G.EspiUtilsAccountDB = { tiles = { banner = { x = 3, y = 4 } } }
            Load()
            _G.EspiUtilsAccountDB.schema = 0
            Load()
            assert.are.same({ x = 3, y = 4 }, _G.EspiUtilsAccountDB.banner)
            assert.is_nil(_G.EspiUtilsAccountDB.tiles)
            assert.are.equal(1, _G.EspiUtilsAccountDB.schema)
        end)
    end)

    describe("schema", function()
        it("leaves a save from a newer version alone", function()
            _G.EspiUtilsDB = { schema = 99, enabled = false, hideResting = false, hideRestingMigrated = true,
                lead = 5, x = 1, y = 2 }
            _G.EspiUtilsAccountDB = { schema = 50, tiles = { banner = { x = 3, y = 4 } } }
            Load()
            local db, account = _G.EspiUtilsDB, _G.EspiUtilsAccountDB
            assert.are.equal(99, db.schema)
            assert.is_false(db.enabled)
            assert.is_false(db.hideResting)
            assert.is_true(db.hideRestingMigrated)
            assert.are.equal(5, db.lead)
            assert.are.equal(1, db.x)
            assert.are.equal(2, db.y)
            assert.are.same({}, db.food) -- made for Food's init; no migration filled it
            assert.are.equal(50, account.schema)
            assert.are.same({ banner = { x = 3, y = 4 } }, account.tiles)
            assert.is_nil(account.banner)
            assert.are.same(INIT_ORDER, RanNames())
        end)

        it("treats a schema that isn't a whole number from 0 as never migrated", function()
            for _, bad in ipairs({ "99", true, {}, -1, 1.5 }) do
                _G.EspiUtilsDB = { schema = bad, lead = 5, x = 1 }
                _G.EspiUtilsAccountDB = { schema = bad, tiles = { banner = { x = 3, y = 4 } } }
                Load()
                assert.are.equal(3, _G.EspiUtilsDB.schema)
                assert.are.same({ hideResting = true, lead = 5 }, _G.EspiUtilsDB.food)
                assert.is_nil(_G.EspiUtilsDB.x)
                assert.are.equal(1, _G.EspiUtilsAccountDB.schema)
                assert.are.same({ x = 3, y = 4 }, _G.EspiUtilsAccountDB.banner)
            end
        end)
    end)

    describe("legacy settings copy", function()
        for _, module in ipairs(LEGACY) do
            local key, db = module.key, module.db
            local copied = ("%s: settings copied from %s."):format(module.title, module.old)

            describe(key, function()
                it("deep-copies the old addon's data once", function()
                    _G[db] = DeepCopy(module.data)
                    Load()
                    local mine = Store(module)[key]
                    assert.are.same(module.data, mine)
                    assert.are_not.equal(_G[db], mine)
                    for k, v in pairs(mine) do
                        if type(v) == "table" then assert.are_not.equal(_G[db][k], v) end
                    end
                    assert.are.equal(mine, Args(key)[1])
                    assert.are.same(module.data, _G[db])
                    assert.is_true(Store(module).migrated[key])
                    assert.are.same({ copied }, addon.messages)

                    _G[db] = { changed = true }
                    Load()
                    assert.are.same(module.data, Store(module)[key])
                    assert.are.same({}, addon.messages)

                    -- Still once after the player resets the module's settings.
                    Store(module)[key] = {}
                    Load()
                    assert.are.same({}, Store(module)[key])
                    assert.are.same({}, addon.messages)
                end)

                it("copies on a later load once the old data appears", function()
                    Load()
                    assert.are.same({}, Store(module)[key])
                    assert.is_nil(Store(module).migrated[key])
                    _G[db] = DeepCopy(module.data)
                    Load()
                    assert.are.same(module.data, Store(module)[key])
                    assert.are.same({ copied }, addon.messages)
                end)

                it("never copies over real settings", function()
                    local real = key == "mouseover" and { spells = { MAGE = { { name = "Mine", kind = "harm" } } } }
                        or { mine = true }
                    _G.EspiUtilsDB, _G.EspiUtilsAccountDB = {}, {}
                    Store(module)[key] = DeepCopy(real)
                    _G[db] = DeepCopy(module.data)
                    Load()
                    assert.are.same(real, Store(module)[key])
                    assert.is_true(Store(module).migrated[key])
                    assert.are.same({}, addon.messages)
                end)

                it("ignores old data that is empty or not a table", function()
                    for _, old in ipairs({ {}, "broken" }) do
                        _G[db] = old
                        Load()
                        assert.are.same({}, Store(module)[key])
                        assert.is_nil(Store(module).migrated[key])
                        assert.are.same({}, addon.messages)
                    end
                end)

                it("copies nothing while the old addon is enabled", function()
                    enabled[module.old] = true
                    _G[db] = DeepCopy(module.data)
                    Load()
                    assert.is_nil(Store(module)[key])
                    assert.is_nil((Store(module).migrated or {})[key])
                    assert.is_nil(Args(key))
                    assert.are.same(module.data, _G[db])
                    assert.are.equal("legacy", addon.offReason[key])
                    assert.is_nil(addon.ready[key])
                    assert.are.same({ ("%s is off: disable the old %s addon in the AddOns list and /reload.")
                        :format(module.title, module.old) }, addon.messages)

                    local expected = {}
                    for _, name in ipairs(INIT_ORDER) do
                        if name ~= key then expected[#expected + 1] = name end
                    end
                    assert.are.same(expected, RanNames())

                    -- Disabled again: the copy happens then.
                    enabled[module.old] = nil
                    Load()
                    assert.are.same(module.data, Store(module)[key])
                end)

                it("leaves its own settings alone while the old addon is enabled", function()
                    enabled[module.old] = true
                    _G.EspiUtilsDB, _G.EspiUtilsAccountDB = {}, {}
                    Store(module)[key] = { mine = true }
                    _G[db] = DeepCopy(module.data)
                    Load()
                    assert.are.same({ mine = true }, Store(module)[key])
                end)
            end)
        end

        -- The real init fills the empty table with defaults, so from the second load on it is
        -- never empty.
        describe("bags filled with defaults", function()
            local module = LEGACY[1]
            local key, db = module.key, module.db
            local copied = ("%s: settings copied from %s."):format(module.title, module.old)

            -- Such an init.
            local function Fill(settings)
                if settings.enabled == nil then settings.enabled = true end
                settings.order = settings.order or { top = { 1, 2 }, bottom = { 3 } }
                settings.log = settings.log or {}
            end
            -- What the module saves by itself while played with.
            local function Play(settings) settings.log[1] = "sorted" end
            -- Something only the player does.
            local function Change(settings) settings.order.top[1], settings.order.top[2] = 2, 1 end

            before_each(function() onInit[key] = Fill end)

            it("copies over untouched defaults and keeps a backup", function()
                Load()
                Load()
                assert.is_nil(Store(module).migrated[key])
                Play(Store(module)[key])
                local before = DeepCopy(Store(module)[key])
                onInit[key] = nil -- to see exactly what was copied
                _G[db] = DeepCopy(module.data)
                Load()
                assert.are.same(module.data, Store(module)[key])
                assert.are.same(before, Store(module).legacyReplaced[key])
                assert.is_true(Store(module).migrated[key])
                assert.is_nil(Store(module).legacyDefaults[key])
                assert.are.same({ copied }, addon.messages)

                Store(module)[key].mine = true
                Load()
                assert.is_true(Store(module)[key].mine)
                assert.are.same(before, Store(module).legacyReplaced[key])
                assert.are.same({}, addon.messages)
            end)

            it("copies after a session with both addons enabled", function()
                Load()
                enabled[module.old] = true
                _G[db] = DeepCopy(module.data)
                Load()
                enabled[module.old] = nil
                onInit[key] = nil
                Load()
                assert.are.same(module.data, Store(module)[key])
                assert.are.same({ copied }, addon.messages)
            end)

            it("never copies over a changed setting", function()
                Load()
                Change(Store(module)[key])
                local changed = DeepCopy(Store(module)[key])
                _G[db] = DeepCopy(module.data)
                Load()
                assert.are.same(changed, Store(module)[key])
                assert.is_true(Store(module).migrated[key])
                assert.is_nil(Store(module).legacyReplaced)
                assert.are.same({}, addon.messages)
            end)

            it("remembers a change even if it is undone later", function()
                Load()
                local defaults = DeepCopy(Store(module)[key])
                Change(Store(module)[key])
                Load()
                Store(module)[key] = DeepCopy(defaults)
                _G[db] = DeepCopy(module.data)
                Load()
                assert.are.same(defaults, Store(module)[key])
                assert.are.same({}, addon.messages)
            end)

            it("still counts as untouched when a later version adds a default", function()
                Load()
                onInit[key] = function(settings)
                    Fill(settings)
                    settings.added = true
                end
                Load()
                onInit[key] = nil
                _G[db] = DeepCopy(module.data)
                Load()
                assert.are.same(module.data, Store(module)[key])
                assert.is_true(Store(module).legacyReplaced[key].added)
            end)

            it("treats defaults saved before they were recorded as changed", function()
                _G.EspiUtilsDB, _G.EspiUtilsAccountDB = {}, {}
                Store(module)[key] = {}
                Fill(Store(module)[key])
                local saved = DeepCopy(Store(module)[key])
                _G[db] = DeepCopy(module.data)
                Load()
                assert.are.same(saved, Store(module)[key])
                assert.is_true(Store(module).migrated[key])
            end)

            it("leaves an already migrated player alone", function()
                _G.EspiUtilsDB, _G.EspiUtilsAccountDB = {}, {}
                Store(module).migrated = { [key] = true }
                Store(module)[key] = {}
                Fill(Store(module)[key])
                local saved = DeepCopy(Store(module)[key])
                _G[db] = DeepCopy(module.data)
                Load()
                Load()
                assert.are.same(saved, Store(module)[key])
                assert.are.same({ [key] = true }, Store(module).migrated)
                assert.is_nil(Store(module).legacyDefaults)
                assert.is_nil(Store(module).legacyReplaced)
                assert.are.same({}, addon.messages)
            end)
        end)

        it("records and backs up nothing for mouseover", function()
            local module = LEGACY[2]
            onInit.mouseover = function(settings) settings.spells = settings.spells or {} end
            Load()
            _G.MouseoverMacrosDB = DeepCopy(module.data)
            Load()
            local account = _G.EspiUtilsAccountDB
            assert.are.same(module.data, account.mouseover)
            assert.is_true(account.migrated.mouseover)
            assert.is_nil(account.legacyDefaults.mouseover)
            assert.is_nil(account.legacyReplaced)
        end)

        it("does not copy mouseover data without any spells", function()
            for _, old in ipairs({ { spells = {} }, { spells = { PRIEST = {} } } }) do
                _G.EspiUtilsAccountDB, _G.MouseoverMacrosDB = nil, old
                Load()
                assert.are.same({}, addon.messages)
                assert.are.same({}, _G.EspiUtilsAccountDB.mouseover)
            end
        end)

        it("fills an empty mouseover class list from the old data", function()
            local module = LEGACY[2]
            _G.EspiUtilsAccountDB = { mouseover = { spells = { PRIEST = {} } } }
            _G.MouseoverMacrosDB = DeepCopy(module.data)
            Load()
            assert.are.same(module.data, _G.EspiUtilsAccountDB.mouseover)
        end)

        it("treats an old addon the client does not have as disabled", function()
            _G.C_AddOns.DoesAddOnExist = function() return false end
            _G.C_AddOns.GetAddOnEnableState = function() return 2 end
            Load()
            assert.are.same(INIT_ORDER, RanNames())
        end)

        it("falls back to IsAddOnLoaded without C_AddOns", function()
            _G.C_AddOns = nil
            _G.IsAddOnLoaded = function(name) return name == "EspiBagRules" end
            Load()
            assert.are.equal("legacy", addon.offReason.bags)
            assert.is_true(addon.ready.mouseover)
        end)
    end)

    describe("off modules' commands", function()
        local COMMANDS = {
            bags = { { "ESPIUTILS_BAGS", "sort" }, { "ESPIUTILS", "bags sort" }, { "ESPIUTILS", "bag" } },
            mouseover = { { "ESPIUTILS_MO", "list" }, { "ESPIUTILS", "mouseover list" }, { "ESPIUTILS", "mo" } },
        }

        local function AssertOff(key, message)
            for _, command in ipairs(COMMANDS[key]) do
                local made, printed = Slash(command[1], command[2])
                assert.are.same({ message }, printed)
                for _, call in ipairs(made) do assert.are.equal("refresh", call[1]) end
            end
        end

        for _, module in ipairs(LEGACY) do
            it("says to disable the old addon: " .. module.key, function()
                enabled[module.old] = true
                Load()
                AssertOff(module.key, ("%s is off: disable the old %s addon in the AddOns list and /reload.")
                    :format(module.title, module.old))
                local made = Slash("ESPIUTILS", module.key .. " options")
                assert.are.same({ { "open", module.key } }, made)
            end)

            it("says it failed to start: " .. module.key, function()
                failing[module.key] = true
                Load()
                assert.are.equal("error", addon.offReason[module.key])
                assert.is_nil(addon.ready[module.key])
                AssertOff(module.key,
                    module.title .. " is off: it failed to start. /reload, and report the error if it comes back.")
            end)
        end
    end)

    describe("the other modules, off", function()
        -- init name -> a command of the module and what the command prints instead of running.
        local AGAIN = " failed to start. /reload, and report the error if it comes back."
        local OFF = {
            food = { "food status", "The food reminder is off: it" .. AGAIN },
            timed = { "water status", "Timed reminders are off: they" .. AGAIN },
            custom = { "custom list", "Custom reminders are off: they" .. AGAIN },
            rebuff = { "rebuff", "Rebuff reminders are off: they" .. AGAIN },
            quests = { "quests on", "Quest sort is off: it" .. AGAIN },
            materials = { "mats", "Materials are off: they" .. AGAIN },
            boosh = { "boosh", "Boosh is off: it" .. AGAIN },
            thanks = { "thanks on", "Buff Thanks are off: they" .. AGAIN },
            minimap = { "minimap show", "The minimap button is off: it" .. AGAIN },
            options = { "options", "The settings window is off: it" .. AGAIN },
        }

        for name, off in pairs(OFF) do
            it("say why instead of running their command: " .. name, function()
                failing[name] = true
                Load()
                local made, printed = Slash("ESPIUTILS", off[1])
                assert.are.same({}, made)
                assert.are.same({ off[2] }, printed)
            end)
        end

        local LACKS = "this client lacks the game functions "
        local UNSUPPORTED = {
            food = { "food status", "The food reminder is off: " .. LACKS .. "it needs." },
            rebuff = { "rebuff on", "Rebuff reminders are off: " .. LACKS .. "they need." },
            quests = { "quests sort", "Quest sort is off: " .. LACKS .. "it needs." },
            materials = { "mats on", "Materials are off: " .. LACKS .. "they need." },
            mouseover = { "mouseover list", "Mouseover Macros is off: " .. LACKS .. "it needs." },
        }

        for name, off in pairs(UNSUPPORTED) do
            it("say the client is unsupported, not that they failed: " .. name, function()
                unsupported[name] = true
                Load()
                assert.are.same(INIT_ORDER, RanNames())
                assert.are.same({}, addon.messages) -- nothing at login
                assert.are.same({}, errors)
                assert.are.equal("unsupported", addon.offReason[name])
                assert.is_nil(addon.ready[name])
                local made, printed = Slash("ESPIUTILS", off[1])
                assert.are.same({}, made)
                assert.are.same({ off[2] }, printed)
            end)
        end

        it("still open their settings page, which says why", function()
            failing.food = true
            Load()
            assert.are.same({ { "open", "food" } }, (Slash("ESPIUTILS", "food options")))
        end)

        it("can't open a page while the settings window is off", function()
            failing.options = true
            Load()
            local made, printed = Slash("ESPIUTILS", "food options")
            assert.are.same({}, made)
            assert.are.same({ OFF.options[2] }, printed)
        end)
    end)

    it("starts the modules when the general settings or the banner fail", function()
        failing.general, failing.banner = true, true
        Load()
        assert.are.same(INIT_ORDER, RanNames())
        assert.are.equal(2, #errors)
    end)

    it("starts the modules after a failed migration, and tries it again on the next load", function()
        local broke = false -- only the migration's write fails, not the later one for Food's init
        _G.EspiUtilsDB = setmetatable({ schema = 1 }, { __newindex = function(t, k, v)
            if k == "food" and not broke then
                broke = true
                error("migration broke")
            end
            rawset(t, k, v)
        end })
        Load()
        assert.are.same(INIT_ORDER, RanNames())
        assert.are.equal(1, #errors)
        assert.are.equal(2, _G.EspiUtilsDB.schema)
        setmetatable(_G.EspiUtilsDB, nil)
        Load()
        assert.are.equal(0, #errors)
        assert.are.equal(3, _G.EspiUtilsDB.schema)
    end)

    describe("a failing init", function()
        local TITLES = {
            food = "The food reminder", timed = "Timed reminders", custom = "Custom reminders", rebuff = "Rebuff reminders", bags = "Bag Rules",
            quests = "Quest sort", materials = "Materials", mouseover = "Mouseover Macros",
            boosh = "Boosh", thanks = "Buff Thanks", minimap = "The minimap button", options = "The settings window",
        }

        for _, name in ipairs(INIT_ORDER) do
            if TITLES[name] then
                it("does not stop the rest: " .. name, function()
                    failing[name] = true
                    Load()
                    assert.are.same(INIT_ORDER, RanNames())
                    assert.are.same({ TITLES[name] .. " failed to start. See the error above." }, addon.messages)
                    assert.are.equal(1, #errors)
                    assert.is_truthy(tostring(errors[1]):find(name .. " broke", 1, true))
                end)
            end
        end
    end)

    describe("commands", function()
        before_each(function() Load() end)

        local function Check(message, ...)
            local made = Slash("ESPIUTILS", message)
            assert.are.same({ ... }, made, message)
        end
        local refresh = { "refresh" }

        it("registers the slash words", function()
            assert.are.same({ "/espiutils", "/espi", "/bagrules", "/brules", "/momacro",
                "/mouseovermacros" }, { _G.SLASH_ESPIUTILS1, _G.SLASH_ESPIUTILS2, _G.SLASH_ESPIUTILS_BAGS1,
                _G.SLASH_ESPIUTILS_BAGS2, _G.SLASH_ESPIUTILS_MO1, _G.SLASH_ESPIUTILS_MO2 })
        end)

        it("passes the lowercased action and the value with its case", function()
            Check("  FOOD   Lead  30 ", { "food", "lead", "30" }, refresh)
            Check("rebuff Test", { "rebuff", "test", "" }, refresh)
            Check("quests Order High", { "quests", "order", "High" }, refresh)
            Check("quest sort", { "quests", "sort", "" }, refresh)
            Check("custom Add 30 Feed the Cat", { "custom", "add", "30 Feed the Cat" }, refresh)
            Check("mats add 5", { "materials", "add", "5" }, refresh)
            Check("materials", { "materials", "", "" }, refresh)
            Check("boosh Guild On", { "boosh", "guild", "On" }, refresh)
            Check("bewsh", { "boosh", "", "" }, refresh)
            Check("thanks ON", { "thanks", "on", "" }, refresh)
            Check("thank", { "thanks", "", "" }, refresh)
        end)

        it("passes the typed word to the timed reminders", function()
            for _, word in ipairs({ "posture", "water", "standup" }) do
                Check(word:upper() .. " Interval 20", { "timed", word, "interval", "20" }, refresh)
            end
        end)

        it("gives the legacy modules the lowercased action and the value as typed", function()
            Check("bags Group Junk OFF", { "bags", "group", "Junk OFF" }, refresh)
            Check("bag", { "bags", "", "" }, refresh)
            Check("mouseover add Flash Heal", { "mouseover", "add", "Flash Heal" }, refresh)
            Check("mo Harm Smite", { "mouseover", "harm", "Smite" }, refresh)
        end)

        it("takes the standalone addons' short commands", function()
            for list, key in pairs({ ESPIUTILS_BAGS = "bags", ESPIUTILS_MO = "mouseover" }) do
                assert.are.same({ { key, "add", "Flash Heal" }, refresh }, (Slash(list, "  Add Flash Heal ")))
                assert.are.same({ { key, "", "" }, refresh }, (Slash(list, nil)))
                assert.are.same({ { "open", key } }, (Slash(list, "options")))
            end
        end)

        it("opens the main settings page", function()
            for _, word in ipairs({ "options", "config", "Settings" }) do
                Check(word, { "open" }, refresh)
            end
        end)

        it("opens a module's settings page without running its command", function()
            local pages = { food = "food", rebuff = "rebuff", posture = "timed", water = "timed", standup = "timed",
                custom = "timed",
                bags = "bags", bag = "bags", quests = "quests", quest = "quests", mats = "materials",
                materials = "materials", mouseover = "mouseover",
                mo = "mouseover", boosh = "bewsh", bewsh = "bewsh",
                thanks = "thanks", thank = "thanks" }
            for word, page in pairs(pages) do
                Check(word .. " options", { "open", page })
                Check(word .. " CONFIG", { "open", page })
            end
        end)

        it("moves the banner and the minimap button, then refreshes", function()
            Check("move", { "toggleMove" }, refresh)
            Check("move reset", { "bannerReset" }, refresh)
            Check("minimap show", { "minimapShown", true }, refresh)
            Check("minimap hide", { "minimapShown", false }, refresh)
            Check("minimap reset", { "minimapReset" }, refresh)
        end)

        it("turns the sound on and off, steps it and sets the snooze", function()
            local general = { sound = false, snooze = 5 }
            addon.General = {
                MAX_SNOOZE = 60,
                GetSettings = function() return general end,
                Set = function(key, value) general[key] = value end,
                SoundLabel = function() return "Map ping" end,
                NextSound = Record("nextSound"),
                GetSnooze = function() return general.snooze end,
                SetSnooze = function(n)
                    if not n or n < 1 or n > 60 then return false end
                    general.snooze = n
                    return true
                end,
            }
            local function Printed(message)
                local made, printed = Slash("ESPIUTILS", message)
                return printed[1], made
            end
            assert.are.equal("Click an alert to fix it: on.", (Printed("click on")))
            assert.are.equal("Click an alert to fix it: off.", (Printed("click off")))
            assert.are.equal("Click an alert to fix it: off.", (Printed("click")))
            assert.are.equal("Use /espiutils click [on | off | status].", (Printed("click loud")))
            assert.are.equal("Alert sound: off (Map ping).", (Printed("sound")))
            assert.are.equal("Alert sound: on (Map ping).", (Printed("Sound ON")))
            assert.are.equal("Alert sound: off (Map ping).", (Printed("sound off")))
            local _, made = Printed("sound next")
            assert.are.same({ { "nextSound" }, { "refresh" } }, made)
            assert.are.equal("Use /espiutils sound [on | off | next | status].", (Printed("sound loud")))
            assert.are.equal("Right-click snoozes posture, water and stand up for 5 min.", (Printed("snooze")))
            assert.are.equal("Right-click snoozes posture, water and stand up for 15 min.", (Printed("snooze 15")))
            for _, bad in ipairs({ "snooze 61", "snooze soon" }) do
                assert.are.equal("Enter a whole number from 1 to 60 minutes.", (Printed(bad)))
            end
            assert.are.equal(15, general.snooze)
            -- The line about custom reminders is only true while that module runs.
            local custom = "Your custom reminders use the same snooze."
            for _, ready in ipairs({ true, false }) do
                addon.ready.custom = ready
                local _, printed = Slash("ESPIUTILS", "snooze")
                assert.are.equal(ready and custom or nil, printed[2])
            end
        end)

        it("prints the version", function()
            local _, printed = Slash("ESPIUTILS", "version")
            assert.are.same({ "Version 9.8.7" }, printed)
        end)

        it("prints help for no word or an unknown one", function()
            for _, message in ipairs({ "", "nonsense on" }) do
                local made, printed = Slash("ESPIUTILS", message)
                assert.are.same({}, made)
                assert.is_true(#printed > 1)
                for _, line in ipairs(printed) do assert.are.equal("/espiutils ", line:sub(1, 11)) end
            end
        end)

        it("still starts when the files it reads while loading failed to load", function()
            Load(nil, { "Timed", "Bewsh", "Thanks", "QuestSort", "Materials" })
            assert.are.same(INIT_ORDER, RanNames())
            local _, printed = Slash("ESPIUTILS", "")
            local help = table.concat(printed, "\n")
            assert.is_truthy(help:find("/espiutils boosh (or bewsh)  - level-up notification", 1, true))
            assert.is_truthy(help:find("/espiutils version", 1, true))
        end)
    end)
end)
