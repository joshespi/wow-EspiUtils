-- Shared helpers for the specs. Loaded with require "helpers" (see .busted, lpath).
local M = {}

-- Captures _G[name] for each name; the returned function puts them all back, nil included.
function M.SaveGlobals(names)
    local saved = {}
    for _, name in ipairs(names) do saved[name] = _G[name] end
    return function()
        for _, name in ipairs(names) do _G[name] = saved[name] end
    end
end

-- Loads the real Core.lua into addon. Its few load-time globals get stand-ins for the load
-- only, where the spec hasn't stubbed them. Stub C_Container, C_Secrets, issecretvalue, Enum
-- and the like first: Core.lua reads those once, while it loads.
local function LoadCore(addon)
    local restore = M.SaveGlobals({ "CreateFrame", "Enum", "UnitClass" })
    _G.CreateFrame = _G.CreateFrame or M.FakeUI().CreateFrame
    _G.Enum = _G.Enum or {}
    _G.UnitClass = _G.UnitClass or function() return "Warrior", "WARRIOR" end
    local chunk = assert(loadfile("Core.lua"))
    local ok, err = pcall(chunk, "EspiUtils", addon)
    restore()
    assert(ok, err)
end

-- A fake addon namespace with the real shared helpers from Util.lua, Core.lua and
-- Widgets.lua. Print and the functions Printer() returns append each line, untagged, to
-- addon.messages instead of the chat. extra's keys replace any of them.
function M.FakeAddon(extra)
    local addon = { messages = {} }
    assert(loadfile("Util.lua"))("EspiUtils", addon)
    LoadCore(addon)
    assert(loadfile("Widgets.lua"))("EspiUtils", addon)
    addon.Print = function(msg) addon.messages[#addon.messages + 1] = msg end
    addon.Printer = function() return addon.Print end
    for k, v in pairs(extra or {}) do addon[k] = v end
    return addon
end

-- Materials breakdown lookups by item ID: the raw row and the craft step, or nil.
function M.RowOf(result, id)
    for _, row in ipairs(result.raw) do if row.id == id then return row end end
end
function M.StepOf(result, id)
    for _, step in ipairs(result.steps) do if step.id == id then return step end end
end

-- WoW's CopyTable: a copy that shares no nested table with value. Other values come back as is.
function M.CopyTable(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = M.CopyTable(v) end
    return copy
end

-- WoW's wipe: empties t in place and returns it.
function M.Wipe(t)
    for k in pairs(t) do t[k] = nil end
    return t
end

-- Stand-in for the global strtrim.
function M.Strtrim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Fake WoW UI ------------------------------------------------------------------------------
-- Widgets are plain tables that record what the addon set on them. Only the methods the
-- addon's UI code calls are here; add to the list when a spec needs another.

local Widget = {}
Widget.__index = Widget

local NOOPS = { "SetSize", "SetWidth", "SetHeight", "SetJustifyH", "SetWordWrap", "SetBackdrop",
    "SetBackdropColor", "SetFrameStrata", "SetAllPoints", "SetAutoFocus", "SetNumeric",
    "SetMaxLetters", "RegisterEvent", "UnregisterAllEvents" }
for _, name in ipairs(NOOPS) do Widget[name] = function() end end

function Widget:SetPoint(...) self.points[#self.points + 1] = { ... } end
function Widget:ClearAllPoints() self.points = {} end
function Widget:SetText(text) self.text = text end
-- WoW returns text as a string, numbers included.
function Widget:GetText() return self.text ~= nil and tostring(self.text) or "" end
function Widget:SetTexture(texture) self.texture = texture end
function Widget:SetShown(on)
    self.shown = on and true or false
    if not on then self:ClearFocus() end -- a hidden edit box can't keep the focus
end
function Widget:Show() self:SetShown(true) end
function Widget:Hide() self:SetShown(false) end
function Widget:IsShown() return self.shown end
-- Shown, and so is every parent.
function Widget:IsVisible()
    return self.shown and (self.parent == nil or self.parent:IsVisible())
end
function Widget:SetEnabled(on) self.enabled = on and true or false end
function Widget:IsEnabled() return self.enabled end
function Widget:GetFrameStrata() return "MEDIUM" end
function Widget:GetScript(event) return self.scripts[event] end
function Widget:SetScript(event, handler) self.scripts[event] = handler end
-- Runs the event's handler as WoW would: self first, then the event's arguments.
function Widget:Fire(event, ...)
    local handler = self.scripts[event]
    if handler then return handler(self, ...) end
end
function Widget:HasFocus() return self.ui.focus == self end
-- Takes the focus, clearing it from the box that had it.
function Widget:SetFocus()
    if self.ui.focus and self.ui.focus ~= self then self.ui.focus:ClearFocus() end
    self.ui.focus = self
end
function Widget:ClearFocus()
    if self.ui.focus ~= self then return end
    self.ui.focus = nil
    self:Fire("OnEditFocusLost")
end
function Widget:CreateFontString() return self.ui.New("FontString", self) end
function Widget:CreateTexture() return self.ui.New("Texture", self) end

-- Mouse, moving and scale. A spec places a widget by setting w.cx and w.cy.
for _, name in ipairs({ "SetBackdropBorderColor", "SetClampedToScreen", "SetMovable",
    "RegisterForDrag", "SetTexCoord", "RegisterUnitEvent" }) do
    Widget[name] = function() end
end
function Widget:EnableMouse(on) self.mouse = on and true or false end
function Widget:IsMouseEnabled() return self.mouse == true end
function Widget:EnableMouseWheel(on) self.mouseWheel = on and true or false end
function Widget:SetParent(parent) self.parent = parent end
function Widget:IsProtected() return false end
function Widget:RegisterForClicks(...) self.clicks = { ... } end
function Widget:SetAttribute(name, value)
    self.attributes = self.attributes or {}
    self.attributes[name] = value
end
function Widget:StartMoving() self.moving = true end
function Widget:StopMovingOrSizing() self.moving = false end
function Widget:SetScale(scale) self.scale = scale end
function Widget:GetScale() return self.scale or 1 end
function Widget:GetEffectiveScale()
    return self:GetScale() * (self.parent and self.parent:GetEffectiveScale() or 1)
end
function Widget:GetCenter() return self.cx, self.cy end

-- Animation groups record whether they are playing. Their animations ignore every setting.
function Widget:CreateAnimationGroup()
    local group = { playing = false }
    function group.Play() group.playing = true end
    function group.Stop() group.playing = false end
    function group.IsPlaying() return group.playing end
    function group.SetToFinalAlpha() end
    function group.CreateAnimation()
        local function Noop() end
        return { SetFromAlpha = Noop, SetToAlpha = Noop, SetDuration = Noop }
    end
    return group
end

-- A fake UI: ui.CreateFrame replaces the global, ui.created lists every widget in creation
-- order (widget.seq is its place), ui.focus is the edit box with the focus.
function M.FakeUI()
    local ui = { created = {} }
    function ui.New(kind, parent, template)
        local w = setmetatable({ kind = kind, parent = parent, template = template, ui = ui,
            shown = true, enabled = true, points = {}, scripts = {} }, Widget)
        ui.created[#ui.created + 1] = w
        w.seq = #ui.created
        if template == "BasicFrameTemplateWithInset" then w.TitleText = ui.New("FontString", w) end
        return w
    end
    function ui.CreateFrame(kind, _, parent, template) return ui.New(kind, parent, template) end
    -- Widgets matching every key of fields (kind, parent, template, text, ...), in creation order.
    function ui.Find(fields)
        local found = {}
        for _, w in ipairs(ui.created) do
            local match = true
            for k, v in pairs(fields) do
                if w[k] ~= v then match = false break end
            end
            if match then found[#found + 1] = w end
        end
        return found
    end
    return ui
end

-- What NewCopyWindow needs beyond the widgets above, added to ui's new widgets: the
-- multi-line box's setup, and highlighted, the number of times its text was selected.
function M.AddCopyWindowStubs(ui)
    local New = ui.New
    function ui.New(...)
        local w = New(...)
        for _, name in ipairs({ "SetMultiLine", "SetFontObject", "SetScrollChild", "SetCursorPosition" }) do
            w[name] = function() end
        end
        w.highlighted = 0
        function w.HighlightText(self) self.highlighted = self.highlighted + 1 end
        return w
    end
end

-- hooksecurefunc for plain tables: the original method runs first, then the hook, and the
-- original's results are returned.
function M.HookSecureFunc(t, name, hook)
    local original = t[name]
    t[name] = function(...)
        local function Pack(...) return { n = select("#", ...), ... } end -- keeps trailing nils
        local results = Pack(original(...))
        hook(...)
        return (unpack or rawget(table, "unpack"))(results, 1, results.n) -- busted may run Lua 5.4
    end
end

-- A fake C_Timer whose callbacks wait until Flush. timer.pending counts the waiting ones.
function M.FakeTimer()
    local timer = { queue = {} }
    timer.C_Timer = {
        After = function(_, callback) timer.queue[#timer.queue + 1] = callback end,
    }
    function timer.pending() return #timer.queue end
    -- Runs the waiting callbacks, and any they schedule, until none are left. Errors instead of
    -- hanging if callbacks keep scheduling more.
    function timer.Flush()
        local runs = 0
        while #timer.queue > 0 do
            runs = runs + 1
            assert(runs <= 1000, "C_Timer callbacks never settled")
            table.remove(timer.queue, 1)()
        end
    end
    return timer
end

-- A fake clock: clock.GetTime and clock.C_Timer (After, NewTimer with Cancel) share one time,
-- which only Advance moves. clock.pending counts the timers still waiting to run.
function M.FakeClock(start)
    local now, timers = start or 0, {}
    local clock = {}

    local function Add(delay, callback)
        local timer = { due = now + delay, callback = callback }
        function timer.Cancel() timer.cancelled = true end
        timers[#timers + 1] = timer
        return timer
    end
    clock.C_Timer = {
        After = function(delay, callback) Add(delay, function() callback() end) end,
        NewTimer = Add,
    }
    function clock.GetTime() return now end
    function clock.pending()
        local count = 0
        for _, timer in ipairs(timers) do
            if not timer.cancelled then count = count + 1 end
        end
        return count
    end
    -- Moves time on by seconds, running each timer that comes due, earliest first (ties in the
    -- order made), those made along the way included. Advance(0) runs the next-frame ones.
    -- Errors instead of hanging if callbacks keep scheduling more.
    function clock.Advance(seconds)
        local target, runs = now + seconds, 0
        while true do
            local next
            for i, timer in ipairs(timers) do
                if not timer.cancelled and timer.due <= target and (not next or timer.due < timers[next].due) then
                    next = i
                end
            end
            if not next then break end
            runs = runs + 1
            assert(runs <= 1000, "C_Timer callbacks never settled")
            local timer = table.remove(timers, next)
            now = math.max(now, timer.due)
            timer.callback(timer)
        end
        now = target
    end
    return clock
end

-- Frames that remember their events: events.CreateFrame replaces the global, and
-- events.Fire(event, ...) runs OnEvent on every frame registered for the event at that moment.
-- A RegisterUnitEvent frame only gets it when the first argument is one of its units.
-- events.frames lists the frames in creation order. events.registered logs the event of every
-- registration in order, and events.owner[event] is the frame that registered it last; both
-- keep it after it is unregistered. Registering an event set in events.unknown raises an error,
-- as a client without that event does.
function M.FakeEvents()
    local events = { frames = {}, registered = {}, owner = {}, unknown = {} }
    local frames = events.frames

    local function Log(frame, event)
        if events.unknown[event] then error("Attempt to register unknown event " .. event) end
        events.registered[#events.registered + 1] = event
        events.owner[event] = frame
    end

    function events.CreateFrame()
        local frame = { registered = {}, scripts = {} }
        function frame:RegisterEvent(event)
            Log(self, event)
            self.registered[event] = true
        end
        function frame:RegisterUnitEvent(event, ...)
            Log(self, event)
            local units = {}
            for _, unit in ipairs({ ... }) do units[unit] = true end
            self.registered[event] = units
        end
        function frame:UnregisterEvent(event) self.registered[event] = nil end
        function frame:UnregisterAllEvents() self.registered = {} end
        function frame:SetScript(name, fn) self.scripts[name] = fn end
        frames[#frames + 1] = frame
        return frame
    end

    function events.Fire(event, ...)
        local unit = ...
        for _, frame in ipairs(frames) do
            local reg = frame.registered[event]
            if reg == true or (reg and reg[unit]) then frame.scripts.OnEvent(frame, event, ...) end
        end
    end
    return events
end

-- Loads the real Reminder.lua into addon. The returned table is filled with the options of the
-- reminder a module makes afterwards with NewBuffReminderAPI (options.api included). wrap(api),
-- optional, runs before the module gets the API.
function M.LoadBuffReminder(addon, wrap)
    assert(loadfile("Reminder.lua"))("EspiUtils", addon)
    local NewAPI = addon.NewBuffReminderAPI
    local captured = {}
    addon.NewBuffReminderAPI = function(options)
        local api = NewAPI(options)
        for k, v in pairs(options) do captured[k] = v end
        if wrap then wrap(api) end
        return api
    end
    return captured
end

-- Fake professions client -------------------------------------------------------------------

-- The globals FakeCrafting installs.
M.CRAFTING_GLOBALS = { "C_TradeSkillUI", "C_Item", "C_Timer", "CreateFrame", "Enum", "EventUtil",
    "ProfessionsFrame", "InCombatLockdown", "IsShiftKeyDown", "hooksecurefunc", "wipe" }

-- Enum.CraftingReagentType's values.
M.REAGENT_TYPE = { Modifying = 2, Finishing = 3, Basic = 1 }

-- Installs the game globals the Materials files use. opts: tradeSkill (the
-- C_TradeSkillUI table), CreateFrame, timer (a FakeTimer), frame (a ProfessionsFrame, or nil),
-- names and counts (itemID -> name, count), inCombat and shift (functions, false by default).
-- Returns what the stubs saw: requested (item IDs whose data was asked for), countCalls
-- (GetItemCount's arguments), and waitsFor and onAddOnLoaded (EventUtil's addon and callback).
function M.FakeCrafting(opts)
    local calls = { requested = {}, countCalls = {} }
    local names, counts = opts.names or {}, opts.counts or {}
    local function No() return false end

    _G.Enum = { CraftingReagentType = M.REAGENT_TYPE }
    _G.ProfessionsFrame = opts.frame
    _G.EventUtil = {
        ContinueOnAddOnLoaded = function(name, fn) calls.waitsFor, calls.onAddOnLoaded = name, fn end,
    }
    _G.InCombatLockdown = opts.inCombat or No
    _G.IsShiftKeyDown = opts.shift or No
    _G.C_Timer = opts.timer.C_Timer
    _G.CreateFrame = opts.CreateFrame
    _G.hooksecurefunc = M.HookSecureFunc
    _G.wipe = M.Wipe
    _G.C_Item = {
        GetItemNameByID = function(id) return names[id] end,
        RequestLoadItemDataByID = function(id) calls.requested[#calls.requested + 1] = id end,
        GetItemCount = function(id, ...)
            calls.countCalls[#calls.countCalls + 1] = { id = id, ... }
            return counts[id]
        end,
        GetItemIconByID = function(id) return "icon" .. id end,
    }
    _G.C_TradeSkillUI = opts.tradeSkill
    return calls
end

-- Loads the real Materials files into addon in TOC order, after FakeCrafting.
function M.LoadMaterials(addon)
    assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
    assert(loadfile("MaterialsPanel.lua"))("EspiUtils", addon)
    assert(loadfile("MaterialsTooltip.lua"))("EspiUtils", addon)
    assert(loadfile("Materials.lua"))("EspiUtils", addon)
end

-- A fake ProfessionsFrame made with ui: CraftingPage.SchematicForm with an Init method and
-- CraftingPage.CreateMultipleInputBox with GetValue and SetValue (box.value, 1 to start).
function M.FakeProfessionsFrame(ui)
    local frame = ui.New("Frame")
    local form = ui.New("Frame", frame)
    function form.Init() end
    local box = ui.New("EditBox", frame)
    box.value = 1
    function box.GetValue(self) return self.value end
    function box.SetValue(self, value) self.value = value end
    frame.CraftingPage = { SchematicForm = form, CreateMultipleInputBox = box }
    return frame
end

return M
