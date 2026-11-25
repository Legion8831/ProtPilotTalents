local addon, addonData = ...
local driver = CreateFrame("Frame")
local db, panel, draft, draftLabel, message, update, builds
local choosingBuild = false
local overlays = {}
local MAX_POINTS = 56

-- The screenshot's allocation, with Protection first for earlier Shield Slam.
local preset = {}
for _, step in ipairs({
    {"Shield Specialization", 5}, {"Anticipation", 5}, {"Last Stand", 1},
    {"Master of Defense", 2}, {"Defiance", 3}, {"Vanguard", 1},
    {"Improved Revenge", 3}, {"Concussion Blow", 1}, {"Improved Shield Wall", 2},
    {"Focused Rage", 2}, {"Bastion", 5}, {"Shield Slam", 1},
    {"Cruelty", 5}, {"Deflection", 5}, {"Unbridled Wrath", 5}, {"Enrage", 5},
}) do
    for _ = 1, step[2] do
        preset[#preset + 1] = step[1]
    end
end

local function copy(source)
    local result = {}
    for i, value in ipairs(source) do
        result[i] = value
    end
    return result
end


local function readNodes()
    local spec = C_SpecializationInfo
    local configID
    if spec and spec.GetActiveSpecGroup and spec.GetCombatConfigIDForSpecGroup then
        local group = spec.GetActiveSpecGroup()
        configID = group and spec.GetCombatConfigIDForSpecGroup(group)
    end
    if not configID and C_ClassTalents and C_ClassTalents.GetActiveConfigID then
        configID = C_ClassTalents.GetActiveConfigID()
    end
    local config = configID and C_Traits.GetConfigInfo(configID)
    if not config or not config.treeIDs then return end

    local nodes, byName = {}, {}
    for _, treeID in ipairs(config.treeIDs) do
        for _, id in ipairs(C_Traits.GetTreeNodes(treeID) or {}) do
            local info = C_Traits.GetNodeInfo(configID, id)
            -- The published Forever trees use one entry per talent node.
            if info and info.maxRanks and info.maxRanks > 0 and info.entryIDs and #info.entryIDs == 1 then
                local entry = C_Traits.GetEntryInfo(configID, info.entryIDs[1])
                local definition = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
                local name = definition and definition.spellID and C_Spell.GetSpellName(definition.spellID)
                if name then
                    local node = {
                        id = id, name = name, max = info.maxRanks,
                        applied = info.activeRank or info.ranksPurchased or 0,
                        current = info.currentRank or info.ranksPurchased or info.activeRank or 0,
                    }
                    nodes[id] = node
                    byName[name] = byName[name] == nil and node or false
                end
            end
        end
    end
    if next(nodes) then return nodes, byName end
end

local function resolve(key, nodes, byName)
    if type(key) == "number" then return nodes[key] end
    return byName[key]
end

local function progress(plan, nodes, byName)
    local goals, seen, missing, matched = {}, {}, 0, 0
    local nextNode, nextRank, firstUnmapped
    for _, key in ipairs(plan) do
        local node = resolve(key, nodes, byName)
        if node then
            local rank = (seen[node.id] or 0) + 1
            seen[node.id] = rank
            goals[node.id] = rank
            if rank > node.max then
                missing = missing + 1
                if not nextNode then firstUnmapped = true end
            else
                if node.applied >= rank then matched = matched + 1 end
                if not nextNode and not firstUnmapped and node.current < rank then
                    nextNode, nextRank = node, rank
                end
            end
        else
            missing = missing + 1
            if not nextNode then firstUnmapped = true end
        end
    end
    return goals, nextNode, nextRank, missing, matched
end

local function makeButton(parent, label, width, x, callback)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 23)
    button:SetPoint("TOPLEFT", x, -7)
    button:SetText(label)
    button:SetScript("OnClick", function()
        callback()
        update(panel:GetParent())
    end)
    return button
end

local function createPanel(frame)
    panel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    panel:SetSize(535, 73)
    panel:SetPoint("BOTTOM", PlayerSpellsFrame, "TOP", 0, 8)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:SetFrameLevel(frame:GetFrameLevel() + 15)
    panel:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1})
    panel:SetBackdropColor(0.055, 0.07, 0.10, 0.98)
    panel:SetBackdropBorderColor(0.42, 0.34, 0.21, 1)
    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 12, -12)
    panel.status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    panel.status:SetPoint("TOPLEFT", 12, -34)
    panel.status:SetPoint("TOPRIGHT", -12, -34)
    panel.status:SetJustifyH("LEFT")
    panel.detail = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.detail:SetPoint("TOPLEFT", 12, -54)
    panel.detail:SetPoint("TOPRIGHT", -12, -54)
    panel.detail:SetJustifyH("LEFT")

    panel.builds = makeButton(panel, "Builds", 86, 263, function()
        choosingBuild = not choosingBuild
    end)
    panel.picker = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    panel.picker:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", 0, -4)
    panel.picker:SetSize(420, #builds * 25 + 14)
    panel.picker:SetClampedToScreen(true)
    panel.picker:SetFrameLevel(panel:GetFrameLevel() + 5)
    panel.picker:SetBackdrop(panel:GetBackdrop())
    panel.picker:SetBackdropColor(0.055, 0.07, 0.10, 1)
    panel.picker:SetBackdropBorderColor(0.42, 0.34, 0.21, 1)
    panel.picker:EnableMouse(true)
    for index, build in ipairs(builds) do
        local choice = build
        local button = makeButton(panel.picker, choice.spec .. " | " .. choice.label, 402, 9, function()
            draft, draftLabel = copy(choice.plan), choice.spec
            choosingBuild = false
            message = "Loaded " .. choice.spec .. ". Click Save Plan to use this build."
        end)
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", 9, -7 - (index - 1) * 25)
    end

    panel.edit = makeButton(panel, "Plan Mode", 86, 356, function()
        draft, draftLabel, message = copy(db.plan), db.label, nil
        choosingBuild = false
    end)
    panel.toggle = makeButton(panel, "Hide", 76, 449, function()
        db.hidden = not db.hidden
        choosingBuild = false
    end)
    panel.clear = makeButton(panel, "Blank", 51, 175, function()
        draft, draftLabel, message = {}, nil, "Blank draft. Click talents in the order you want them."
    end)
    panel.undo = makeButton(panel, "Undo", 51, 230, function()
        if #draft > 0 then table.remove(draft) end
        message = nil
    end)
    panel.restore = makeButton(panel, "Builds", 58, 285, function()
        choosingBuild = not choosingBuild
    end)
    panel.cancel = makeButton(panel, "Cancel", 62, 347, function()
        draft, draftLabel, message = nil, nil, nil
        choosingBuild = false
    end)
    panel.save = makeButton(panel, "Save Plan", 110, 414, function()
        db.plan, db.label, db.hidden = draft, draftLabel, false
        draft, draftLabel, message = nil, nil, nil
        choosingBuild = false
    end)
end

local function getOverlay(button)
    if overlays[button] then return overlays[button] end

    local display = CreateFrame("Frame", nil, button)
    display:SetAllPoints(button)
    display:EnableMouse(false)
    display:SetFrameLevel(button:GetFrameLevel() + 5)
    display.lines = {}
    for _, side in ipairs({"TOP", "BOTTOM", "LEFT", "RIGHT"}) do
        local line = display:CreateTexture(nil, "OVERLAY")
        if side == "TOP" or side == "BOTTOM" then
            line:SetHeight(2)
            line:SetPoint(side .. "LEFT", -2, 0)
            line:SetPoint(side .. "RIGHT", 2, 0)
        else
            line:SetWidth(2)
            line:SetPoint("TOP" .. side, side == "LEFT" and -2 or 2, 0)
            line:SetPoint("BOTTOM" .. side, side == "LEFT" and -2 or 2, 0)
        end
        display.lines[#display.lines + 1] = line
    end

    local function badge(anchor, relativeAnchor, offset)
        local label = display:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint(anchor, display, relativeAnchor, 0, offset)
        local background = display:CreateTexture(nil, "ARTWORK")
        background:SetPoint("TOPLEFT", label, -4, 2)
        background:SetPoint("BOTTOMRIGHT", label, 4, -2)
        background:SetColorTexture(0.04, 0.05, 0.07, 0.96)
        return label, background
    end

    display.rank, display.rankBg = badge("TOP", "BOTTOM", -5)
    display.next, display.nextBg = badge("TOP", "TOP", 5)
    -- Only this separate child captures clicks, and only while editing.
    display.editor = CreateFrame("Button", nil, display)
    display.editor:SetAllPoints()
    display.editor:RegisterForClicks("LeftButtonUp")
    display.editor:SetScript("OnClick", function(self)
        local node = self.node
        if not draft or not node or InCombatLockdown() then return end
        if #draft >= MAX_POINTS then
            message = "This plan has reached the 56-point limit."
        elseif self.goal >= node.max then
            message = node.name .. " is already maxed in the draft."
        else
            draft[#draft + 1] = node.id
            self.goal = self.goal + 1
            message = string.format("Point %d added: %s %d/%d", #draft, node.name, self.goal, node.max)
        end
        update(panel:GetParent())
    end)
    display.editor:SetScript("OnEnter", function(self)
        if not self.node then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.node.name)
        GameTooltip:AddLine("Click to add one rank to the draft.", 1, 0.82, 0.35)
        GameTooltip:Show()
    end)
    display.editor:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    display.editor:SetScript("OnHide", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    overlays[button] = display
    return display
end

local function draw(button, node, goal, isNext)
    if not draft and not goal then return end
    local display = getOverlay(button)
    local complete = goal and node.applied >= goal
    local r, g, b = 0.8, 0.57, 0.19
    if isNext then r, g, b = 1, 0.88, 0.36
    elseif complete then r, g, b = 0.43, 0.78, 0.53 end
    for _, line in ipairs(display.lines) do
        line:SetColorTexture(r, g, b, isNext and 1 or 0.8)
        line:SetShown(goal ~= nil)
    end
    if goal then
        if draft then
            display.rank:SetText(string.format("Plan %d/%d", goal, node.max))
        else
            display.rank:SetText(string.format("%d/%d goal", node.applied, goal))
        end
        if complete then
            display.rank:SetTextColor(0.72, 1, 0.77)
        else
            display.rank:SetTextColor(1, 0.91, 0.65)
        end
    end
    display.rank:SetShown(goal ~= nil)
    display.rankBg:SetShown(goal ~= nil)
    display.next:SetText("NEXT")
    display.next:SetTextColor(1, 0.88, 0.36)
    display.next:SetShown(isNext)
    display.nextBg:SetShown(isNext)
    display.editor.node, display.editor.goal = node, goal or 0
    display.editor:SetShown(draft ~= nil)
    display:Show()
    return true
end

local function collectButtons(frame, nodes, buttons)
    for _, child in ipairs({frame:GetChildren()}) do
        if child:IsVisible() and child:GetAlpha() > 0 then
            local id = child.GetNodeID and child:GetNodeID() or child.nodeID
            if nodes[id] and child:IsObjectType("Button") then
                buttons[id] = child
            elseif child ~= panel and child:GetNumChildren() > 0 then
                collectButtons(child, nodes, buttons)
            end
        end
    end
end

update = function(frame)
    local seen = {}
    if not panel then createPanel(frame) end
    panel:Show()
    panel.title:SetText(draft and "ProtPilot  |  Plan Mode" or ("ProtPilot  |  " .. (db.label or "Talent Plan")))
    panel.picker:SetShown(choosingBuild)
    panel.builds:SetShown(not draft)
    panel.edit:SetShown(not draft)
    panel.toggle:SetShown(not draft)
    panel.toggle:SetText(db.hidden and "Show" or "Hide")
    for _, button in ipairs({panel.clear, panel.undo, panel.restore, panel.cancel, panel.save}) do
        button:SetShown(draft ~= nil)
    end

    local nodes, byName = readNodes()
    if not nodes then
        panel.status:SetText("Waiting for your character's talents.")
        panel.detail:SetText("")
    elseif db.hidden and not draft then
        panel.status:SetText("Overlay hidden. Your plan is saved.")
        panel.detail:SetText("")
    else
        local plan = draft or db.plan
        local goals, nextNode, nextRank, missing, matched = progress(plan, nodes, byName)
        local buttons = {}
        collectButtons(frame, nodes, buttons)
        local pending, offPlan, stagedOnPlan = false, 0, false
        for id, node in pairs(nodes) do
            local goal = goals[id] or 0
            pending = pending or node.current ~= node.applied
            stagedOnPlan = stagedOnPlan or (node.current > node.applied and goal > node.applied)
            offPlan = offPlan + math.max(0, node.applied - goal)
            local button = buttons[id]
            if button then
                seen[button] = draw(button, node, goals[id], not draft and node == nextNode)
            end
        end
        if draft then
            panel.status:SetText(string.format("%d planned  |  Click an icon to append a rank", #draft))
            panel.detail:SetText(message or "Blank starts over. Undo removes the last step. Save Plan keeps your changes.")
        else
            if #plan == 0 then
                panel.status:SetText("No points planned. Choose Builds or open Plan Mode.")
            elseif nextNode then
                panel.status:SetText(string.format("Next  |  %s %d/%d   (%d/%d applied)",
                    nextNode.name, nextRank, goals[nextNode.id], matched, #plan))
            elseif missing > 0 then
                panel.status:SetText("The plan contains talents unavailable on this character.")
            elseif matched == #plan then
                panel.status:SetText(string.format("Plan complete  |  %d/%d applied", matched, #plan))
            elseif stagedOnPlan then
                panel.status:SetText("Planned points staged  |  Click Apply Changes")
            else
                panel.status:SetText(string.format("Review your staged changes  |  %d/%d applied", matched, #plan))
            end
            local notes = {}
            if pending then notes[#notes + 1] = "Unapplied changes" end
            if offPlan > 0 then notes[#notes + 1] = string.format("%d applied off plan", offPlan) end
            if missing > 0 then notes[#notes + 1] = string.format("%d unmatched plan points", missing) end
            if nextNode and not buttons[nextNode.id] then notes[#notes + 1] = "Next icon unavailable" end
            panel.detail:SetText(#notes > 0 and table.concat(notes, "  |  ") or
                "Gold: planned  |  Green: goal met  |  Click Blizzard's talent button to spend")
        end
    end
    for button, display in pairs(overlays) do
        if not seen[button] then display:Hide() end
    end
end

driver:RegisterEvent("ADDON_LOADED")
driver:SetScript("OnEvent", function(self, _, name)
    if name ~= addon then return end
    self:UnregisterEvent("ADDON_LOADED")
    local _, class = UnitClass("player")
    builds = addonData.presets[class]
    if not builds then return end
    if class == "WARRIOR" then
        builds[#builds + 1] = {spec = "Protection", label = "Original ProtPilot 5/15/31", plan = preset}
    end
    ProtPilotTalentsDB = ProtPilotTalentsDB or {}
    db = ProtPilotTalentsDB
    if type(db.plan) ~= "table" then
        db.plan = class == "WARRIOR" and copy(preset) or {}
    end

    local elapsed = 0
    self:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed < 0.2 then return end
        elapsed = 0
        local frame = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
        if frame and frame:IsVisible() and not InCombatLockdown() then
            update(frame)
        elseif panel and panel:IsShown() then
            draft, draftLabel, message = nil, nil, nil
            choosingBuild = false
            panel:Hide()
            for _, display in pairs(overlays) do display:Hide() end
        end
    end)
end)
