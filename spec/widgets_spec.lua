-- Unit specs for the widget builders and the row pool, run with: busted spec/widgets_spec.lua

local helpers = require("helpers")

describe("Widgets", function()
    local restore, addon, ui, parent

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame" })
        ui = helpers.FakeUI()
        _G.CreateFrame = ui.CreateFrame
        parent = ui.New("Frame")
        addon = helpers.FakeAddon()
    end)
    after_each(function() restore() end)

    -- Records the size: the fake UI ignores it.
    local function RecordSizes()
        local New = ui.New
        function ui.New(...)
            local w = New(...)
            function w:SetSize(width, height) self.size = { width, height } end
            return w
        end
    end

    describe("NewButton", function()
        it("makes a standard button of the given size and text", function()
            RecordSizes()
            local button = addon.NewButton(parent, 60, 18, "Clear")
            assert.same({ button }, ui.Find({ kind = "Button", parent = parent, template = "UIPanelButtonTemplate" }))
            assert.same({ 60, 18 }, button.size)
            assert.equal("Clear", button:GetText())
        end)

        it("leaves the text alone when none is given", function()
            assert.is_nil(addon.NewButton(parent, 60, 18).text)
        end)
    end)

    describe("NewEditBox", function()
        it("makes a text box of the given size that doesn't grab the focus", function()
            RecordSizes()
            local auto
            local New = ui.New
            function ui.New(...)
                local w = New(...)
                function w:SetAutoFocus(on) auto = on end -- luacheck: ignore 432
                return w
            end
            local box = addon.NewEditBox(parent, 34, 20)
            assert.same({ box }, ui.Find({ kind = "EditBox", parent = parent, template = "InputBoxTemplate" }))
            assert.same({ 34, 20 }, box.size)
            assert.is_false(auto)
        end)

        it("drops the focus on Escape and keeps the text", function()
            local box = addon.NewEditBox(parent, 34, 20)
            box:SetText("abc")
            box:SetFocus()
            box:Fire("OnEscapePressed")
            assert.is_false(box:HasFocus())
            assert.equal("abc", box:GetText())
        end)
    end)

    describe("NewCopyWindow", function()
        local window, box

        before_each(function()
            restore()
            restore = helpers.SaveGlobals({ "CreateFrame", "UISpecialFrames" })
            _G.CreateFrame = ui.CreateFrame
            _G.UISpecialFrames = {}
            helpers.AddCopyWindowStubs(ui)
            window = addon.NewCopyWindow("EspiUtilsTest", "Test", "Nothing is short.")
            box = ui.Find({ kind = "EditBox" })[1]
            window.Open("a\nb")
        end)

        it("selects the text again only when it changes", function()
            local selected = box.highlighted
            box:ClearFocus()
            window.Update("a\nb")
            assert.equal(selected, box.highlighted)
            window.Update("c")
            assert.equal("c", box:GetText())
            assert.equal(selected + 1, box.highlighted)
            assert.is_false(box:HasFocus())
        end)

        it("closes on Escape, registered for when the box has no focus", function()
            assert.is_true(window.IsShown())
            box:Fire("OnEscapePressed")
            assert.is_false(window.IsShown())
            assert.same({ "EspiUtilsTest" }, _G.UISpecialFrames)
        end)
    end)

    describe("NewPool", function()
        local made, pool

        before_each(function()
            made = {}
            pool = addon.NewPool(function(i)
                made[#made + 1] = i
                return ui.New("Frame", parent)
            end)
        end)

        it("makes each row once, on first use", function()
            assert.equal(0, #pool)
            local first, second = pool:Get(1), pool:Get(2)
            assert.are_not.equal(first, second)
            assert.equal(first, pool:Get(1))
            assert.same({ 1, 2 }, made)
            assert.equal(2, #pool)
            assert.equal(second, pool[2])
        end)

        it("hides row n and the later ones, and shows a row again when asked for", function()
            for i = 1, 3 do pool:Get(i) end
            pool:HideFrom(2)
            assert.is_true(pool[1]:IsShown())
            assert.is_false(pool[2]:IsShown())
            assert.is_false(pool[3]:IsShown())
            assert.is_true(pool:Get(2):IsShown())
            assert.is_false(pool[3]:IsShown())
            assert.same({ 1, 2, 3 }, made)
        end)

        it("does nothing when there is no row to hide", function()
            pool:HideFrom(1)
            pool:Get(1)
            pool:HideFrom(2)
            assert.is_true(pool[1]:IsShown())
        end)

        it("never hides a row still in use, so a box keeps its focus", function()
            local boxes = addon.NewPool(function() return addon.NewEditBox(parent, 34, 20) end)
            local box = boxes:Get(1)
            boxes:Get(2)
            box:SetFocus()
            boxes:HideFrom(2)
            boxes:Get(1)
            assert.is_true(box:HasFocus())
        end)

        it("shows and hides through setShown when given", function()
            local calls = {}
            local rows = addon.NewPool(function(i) return { index = i } end,
                function(row, on) calls[#calls + 1] = { row.index, on } end)
            rows:Get(1)
            rows:Get(2)
            rows:HideFrom(2)
            assert.same({ { 1, true }, { 2, true }, { 2, false } }, calls)
        end)
    end)
end)
