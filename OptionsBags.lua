local _, EspiUtils = ...

-- The Bag Rules settings page: its checks and the list that drags bag groups into order.

local Kit = EspiUtils.OptionsKit
local AddNote = Kit.AddNote
local AddChecks = Kit.AddChecks
local AddButtons = Kit.AddButtons
local AddDefaults = Kit.AddDefaults
local Tooltip = Kit.Tooltip

local function AddBagOrder(panel, bags)
    local rowHeight, headerHeight, groupGap, listWidth = 23, 24, 5, 330
    local sizes = { row = rowHeight, header = headerHeight, gap = groupGap }
    local sides = bags.Sides
    -- The page itself scrolls, so the list sits on it at full height and grows the page
    -- through panel.bottom. pageScroll is the page's scroll frame, for scrolling while dragging.
    local pageScroll, listTop = panel:GetParent(), panel.y
    local content = CreateFrame("Frame", nil, panel)
    content:SetPoint("TOPLEFT", 16, listTop)
    content:SetSize(listWidth, 1)

    local marker = content:CreateTexture(nil, "OVERLAY")
    marker:SetSize(listWidth, 2)
    marker:SetColorTexture(1, 0.82, 0, 1)
    marker:Hide()

    local rows, groups = {}, {}
    local dragged

    -- cursor position in UI units, plus frame's top and bottom edges
    local function CursorPosition(frame)
        local x, y = GetCursorPosition()
        local scale = frame:GetEffectiveScale()
        local top, bottom = frame:GetTop(), frame:GetBottom()
        if not (top and bottom) then return end
        return x / scale, y / scale, top, bottom
    end

    -- the cursor's height and the list's top, while the cursor is over the visible part of the list
    local function CursorInList()
        local x, y, top, bottom = CursorPosition(content)
        if not x then return end
        local left, right = content:GetLeft(), content:GetRight()
        if x < left or x > right or y < bottom or y > top then return end
        local _, _, viewTop, viewBottom = CursorPosition(pageScroll)
        if not viewTop or y < viewBottom or y > viewTop then return end
        return y, top
    end

    local function DropTarget()
        local y, top = CursorInList()
        if not y then return end
        return EspiUtils.BagPlan.BagDropPosition(top - y, dragged.section, sides, bags.GetSettings().order, groups, sizes)
    end

    local function StopDrag()
        if dragged then dragged:SetAlpha(1) end
        dragged = nil
        marker:Hide()
        content:SetScript("OnUpdate", nil)
    end

    local function Refresh()
        StopDrag()
        local db, offset = bags.GetSettings(), 0
        for _, side in ipairs(sides) do
            local group, order = groups[side], db.order[side]
            group.start = offset
            group.header:ClearAllPoints()
            group.header:SetPoint("TOPLEFT", 2, -offset - 3)
            offset = offset + headerHeight
            group.empty:ClearAllPoints()
            group.empty:SetPoint("TOPLEFT", 24, -offset - 3)
            group.empty:SetShown(#order == 0)
            for _, section in ipairs(order) do
                local row = rows[section]
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", 0, -offset)
                if row.check then row.check:SetChecked(db[row.setting]) end
                offset = offset + rowHeight
            end
            if #order == 0 then offset = offset + rowHeight end
            group.finish = offset
            offset = offset + groupGap
        end
        content:SetHeight(offset)
        panel.bottom = listTop - offset
        panel.FitHeight()
    end

    local function UpdateDrag(_, elapsed)
        local _, y, top, bottom = CursorPosition(pageScroll)
        if y then -- scrolls the page while the cursor is at or past its top or bottom edge
            local offset = pageScroll:GetVerticalScroll()
            if y > top - 14 then
                pageScroll:SetVerticalScroll(math.max(0, offset - elapsed * 160))
            elseif y < bottom + 14 then
                pageScroll:SetVerticalScroll(math.min(pageScroll:GetVerticalScrollRange(), offset + elapsed * 160))
            end
        end
        local side, _, line = DropTarget()
        marker:SetShown(side ~= nil)
        if side then
            marker:ClearAllPoints()
            marker:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -line + 1)
        end
    end

    for _, side in ipairs(sides) do
        local header = content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        header:SetText(side == "top" and "Top" or "Bottom")
        local empty = content:CreateFontString(nil, "ARTWORK", "GameFontDisable")
        empty:SetText("Drop a group here")
        groups[side] = { header = header, empty = empty }
    end

    for section, info in ipairs(bags.Sections) do
        local row = CreateFrame("Button", nil, content)
        row:SetSize(listWidth, rowHeight)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        row.section, row.setting = section, info.setting
        local grip = row:CreateFontString(nil, "ARTWORK", "GameFontDisable")
        grip:SetPoint("LEFT", 4, 0)
        grip:SetText("::")
        local label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        label:SetPoint("LEFT", 24, 0)
        label:SetText(info.name)
        if info.setting then
            local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
            check:SetSize(22, 22)
            check:SetPoint("RIGHT", -4, 0)
            check:SetScript("OnClick", function(self)
                bags.Set(row.setting, self:GetChecked())
            end)
            Tooltip(check, info.tip or "Give " .. info.name .. " its own sorting group.")
            row.check = check
        end
        row:RegisterForDrag("LeftButton")
        row:SetScript("OnDragStart", function(self)
            dragged = self
            self:SetAlpha(0.5)
            content:SetScript("OnUpdate", UpdateDrag)
            UpdateDrag(content, 0)
        end)
        row:SetScript("OnDragStop", function(self)
            if dragged ~= self then return end
            local side, index = DropTarget()
            if side then bags.MoveSection(self.section, side, index) end
            Refresh()
        end)
        rows[section] = row
    end

    panel:HookScript("OnHide", StopDrag)
    panel.refreshers[#panel.refreshers + 1] = Refresh
    Refresh()
end

function EspiUtils.BuildBagsPage(panel)
    AddNote(panel, "Drag groups to set their order. Top starts at the first slot and Bottom ends at the last. Shift-click either Clean Up button for Blizzard's sort.")
    local bags = EspiUtils.Bags
    AddChecks(panel, bags.GetSettings, bags.Set, {
        { "enabled", "Clean Up button uses this sort", "Off: the button runs Blizzard's sort." },
        { "bank", "Bank Clean Up button uses this sort", "Sorts the open character or warband bank by the groups below. Each bank tab sorts within itself. Off: the button runs Blizzard's sort." },
        { "mergeBank", "Combine stacks with the open bank", "Either Clean Up tops up partial stacks in the open bank from partial stacks in your bags." },
        { "depositReagents", "Deposit reagents when the bank is open", "The bags' Clean Up first sends crafting reagents to the bank, then sorts the rest." },
        { "debug", "Debug output", "Per-pass detail in chat and the log." },
    })
    AddButtons(panel, {
        { label = "Sort now", tip = "Opens your bags if needed, so their layout is used.", onClick = bags.Sort },
        { label = "Preview", tip = "Counts per section in chat; moves nothing.", onClick = bags.Preview },
    })
    AddDefaults(panel, bags.ResetDefaults)
    AddBagOrder(panel, bags)
end
