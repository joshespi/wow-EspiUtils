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

-- A fake addon namespace with the real shared helpers from Util.lua and a stubbed Printer.
-- extra's keys replace them. Printer() returns a print function that appends each line to
-- addon.messages.
function M.FakeAddon(extra)
    local addon = { messages = {} }
    addon.Printer = function()
        return function(msg) addon.messages[#addon.messages + 1] = msg end
    end
    assert(loadfile("Util.lua"))("EspiUtils", addon)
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

-- WoW's wipe: empties t in place and returns it.
function M.Wipe(t)
    for k in pairs(t) do t[k] = nil end
    return t
end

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
function Widget:SetShown(on) self.shown = on and true or false end
function Widget:Show() self.shown = true end
function Widget:Hide() self.shown = false end
function Widget:IsShown() return self.shown end
-- Shown, and so is every parent.
function Widget:IsVisible()
    return self.shown and (self.parent == nil or self.parent:IsVisible())
end
function Widget:SetEnabled(on) self.enabled = on and true or false end
function Widget:IsEnabled() return self.enabled end
function Widget:GetFrameStrata() return "MEDIUM" end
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

-- A fake UI: ui.CreateFrame replaces the global, ui.created lists every widget in creation
-- order (widget.seq is its place), ui.focus is the edit box with the focus.
function M.FakeUI()
    local ui = { created = {} }
    function ui.New(kind, parent, template)
        local w = setmetatable({ kind = kind, parent = parent, template = template, ui = ui,
            shown = true, enabled = true, points = {}, scripts = {} }, Widget)
        ui.created[#ui.created + 1] = w
        w.seq = #ui.created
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
