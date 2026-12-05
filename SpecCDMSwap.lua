local ADDON_NAME = ...

local SpecCDMSwap = CreateFrame("Frame", "SpecCDMSwapEventFrame", UIParent)
SpecCDMSwap:RegisterEvent("ADDON_LOADED")
SpecCDMSwap:RegisterEvent("PLAYER_LOGIN")
SpecCDMSwap:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
SpecCDMSwap:RegisterEvent("PLAYER_TALENT_UPDATE")

local DEFAULTS = {
    primaryLayoutID = nil,
    secondaryLayoutID = nil,
    primaryLabel = "Primary",
    secondaryLabel = "Secondary",
    applyOnAnySpecChange = true,
    promptReloadOnCDMSwitch = true,
    locked = false,
    shown = true,
    showConfigButton = true,
    stackButtons = false,
    scale = 1.0,
    tooltipMode = "mouse",
    point = "CENTER",
    relativePoint = "CENTER",
    x = 0,
    y = -180,
}

StaticPopupDialogs["SPECCDMSWAP_RELOAD_CONFIRM"] = {
    text = "CDM profile changed.\n\nYou must reload your UI before entering combat.",
    button1 = RELOADUI or "Reload UI",
    OnAccept = function()
        ReloadUI()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = false,
    preferredIndex = 3,
}

local pendingSpecSwap = nil
local lastKnownSpecGroup = nil
local mainFrame, primaryBtn, secondaryBtn, configBtn
local settingsCategoryID

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ccff[SpecCDMSwap]|r " .. tostring(msg))
end

local function CopyDefaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            dst[k] = v
        end
    end
end

-- WoW Forever Spec API helpers (C_SpecializationInfo with legacy fallback)
local function GetActiveSpec()
    if C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup then
        return C_SpecializationInfo.GetActiveSpecGroup()
    elseif GetActiveTalentGroup then
        return GetActiveTalentGroup()
    end
    return 1
end

local function SetActiveSpec(groupIndex)
    if C_SpecializationInfo and C_SpecializationInfo.SetActiveSpecGroup then
        C_SpecializationInfo.SetActiveSpecGroup(groupIndex)
        return true
    elseif SetActiveTalentGroup then
        SetActiveTalentGroup(groupIndex)
        return true
    end
    return false
end

-- Cooldown Manager (CDM) API helpers
local function EnsureCooldownViewerLoaded()
    if CooldownViewerSettings and CooldownViewerSettings.GetLayoutManager then
        return true
    end
    if C_AddOns and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, "Blizzard_CooldownViewer")
    elseif LoadAddOn then
        pcall(LoadAddOn, "Blizzard_CooldownViewer")
    end
    return CooldownViewerSettings ~= nil and CooldownViewerSettings.GetLayoutManager ~= nil
end

local function GetLayoutManager()
    if not EnsureCooldownViewerLoaded() then
        return nil
    end
    local ok, manager = pcall(CooldownViewerSettings.GetLayoutManager, CooldownViewerSettings)
    if ok and manager then
        return manager
    end
    return nil
end

local function GetActiveCDMLayoutID()
    local manager = GetLayoutManager()
    if not manager or not manager.GetActiveLayoutID then
        return nil
    end
    local ok, id = pcall(manager.GetActiveLayoutID, manager)
    if ok then
        return tonumber(id)
    end
    return nil
end

local function GetCDMLayouts()
    local layouts = {}
    local manager = GetLayoutManager()
    if not manager or not manager.EnumerateLayouts then
        return layouts
    end

    local ok, iter, state, init = pcall(manager.EnumerateLayouts, manager)
    if not ok or not iter then
        return layouts
    end

    for k, v in iter, state, init do
        local layoutObj = type(v) == "table" and v or (type(k) == "table" and k or nil)
        local rawID = nil
        local name = nil

        if layoutObj then
            rawID = layoutObj.layoutID or layoutObj.id or (layoutObj.GetID and layoutObj:GetID()) or (type(k) == "number" and k or nil)
            name = layoutObj.layoutName or layoutObj.name or (layoutObj.GetName and layoutObj:GetName())
        elseif type(k) == "number" then
            rawID = k
            name = type(v) == "string" and v or nil
        end

        local numID = tonumber(rawID)
        if numID then
            table.insert(layouts, {
                id = numID,
                name = name or ("Layout " .. tostring(numID)),
            })
        end
    end

    table.sort(layouts, function(a, b)
        return a.id < b.id
    end)

    return layouts
end

local function GetCDMLayoutNameByID(layoutID)
    local numID = tonumber(layoutID)
    if not numID then
        return "None"
    end
    local layouts = GetCDMLayouts()
    for _, info in ipairs(layouts) do
        if info.id == numID then
            return string.format("%s (ID %d)", info.name, info.id)
        end
    end
    return string.format("Layout ID %d", numID)
end

local function ApplyCDMLayout(layoutID)
    local numID = tonumber(layoutID)
    if not numID then
        return false
    end

    if InCombatLockdown() then
        Print("Cannot switch CDM profile while in combat.")
        return false
    end

    local manager = GetLayoutManager()
    if not manager or not manager.SetActiveLayoutByID then
        Print("Cooldown Manager (CDM) layout manager is unavailable.")
        return false
    end

    local currentID = GetActiveCDMLayoutID()
    if currentID == numID then
        return true
    end

    local ok, err = pcall(manager.SetActiveLayoutByID, manager, numID)
    if not ok then
        Print("Failed to switch CDM profile (ID " .. tostring(numID) .. "): " .. tostring(err))
        return false
    end

    Print("Switched CDM profile to: " .. GetCDMLayoutNameByID(numID))
    if SpecCDMSwapDB and SpecCDMSwapDB.promptReloadOnCDMSwitch and StaticPopup_Show then
        StaticPopup_Show("SPECCDMSWAP_RELOAD_CONFIRM")
    end
    return true
end

local function ApplyConfiguredCDMForSpec(specGroup)
    if not SpecCDMSwapDB then
        return
    end
    local targetID = nil
    if specGroup == 1 then
        targetID = SpecCDMSwapDB.primaryLayoutID
    elseif specGroup == 2 then
        targetID = SpecCDMSwapDB.secondaryLayoutID
    end

    if targetID then
        ApplyCDMLayout(targetID)
    end
end

-- UI Helpers
local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local function GetSpecLabel(specGroup)
    if specGroup == 1 then
        local label = SpecCDMSwapDB and SpecCDMSwapDB.primaryLabel
        if label and string.trim(label) ~= "" then
            return string.trim(label)
        end
        return DEFAULTS.primaryLabel
    else
        local label = SpecCDMSwapDB and SpecCDMSwapDB.secondaryLabel
        if label and string.trim(label) ~= "" then
            return string.trim(label)
        end
        return DEFAULTS.secondaryLabel
    end
end

local function UpdateButtonStates()
    if not mainFrame then
        return
    end
    local active = GetActiveSpec()
    primaryBtn:SetText(GetSpecLabel(1))
    secondaryBtn:SetText(GetSpecLabel(2))

    local pWidth = math.max(82, math.ceil(primaryBtn:GetTextWidth() or 0) + 20)
    local sWidth = math.max(82, math.ceil(secondaryBtn:GetTextWidth() or 0) + 20)
    local showConfig = (SpecCDMSwapDB == nil or SpecCDMSwapDB.showConfigButton ~= false)
    local stacked = (SpecCDMSwapDB and SpecCDMSwapDB.stackButtons) and true or false

    primaryBtn:ClearAllPoints()
    secondaryBtn:ClearAllPoints()
    configBtn:ClearAllPoints()

    if stacked then
        local rowWidth = math.max(pWidth, sWidth)
        primaryBtn:SetWidth(rowWidth)
        secondaryBtn:SetWidth(rowWidth)

        primaryBtn:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 5, -5)
        secondaryBtn:SetPoint("TOPLEFT", primaryBtn, "BOTTOMLEFT", 0, -4)

        if showConfig then
            configBtn:Show()
            configBtn:SetPoint("RIGHT", mainFrame, "RIGHT", -5, 0)
            mainFrame:SetSize(5 + rowWidth + 4 + 24 + 5, 62)
        else
            configBtn:Hide()
            mainFrame:SetSize(5 + rowWidth + 5, 62)
        end
    else
        primaryBtn:SetWidth(pWidth)
        secondaryBtn:SetWidth(sWidth)

        primaryBtn:SetPoint("LEFT", mainFrame, "LEFT", 5, 0)
        secondaryBtn:SetPoint("LEFT", primaryBtn, "RIGHT", 4, 0)

        if showConfig then
            configBtn:Show()
            configBtn:SetPoint("LEFT", secondaryBtn, "RIGHT", 4, 0)
            mainFrame:SetSize(5 + pWidth + 4 + sWidth + 4 + 24 + 5, 34)
        else
            configBtn:Hide()
            mainFrame:SetSize(5 + pWidth + 4 + sWidth + 5, 34)
        end
    end

    if active == 1 then
        primaryBtn.activeGlow:Show()
        secondaryBtn.activeGlow:Hide()
        primaryBtn:GetFontString():SetTextColor(1, 0.85, 0.2)
        secondaryBtn:GetFontString():SetTextColor(0.85, 0.85, 0.85)
    elseif active == 2 then
        primaryBtn.activeGlow:Hide()
        secondaryBtn.activeGlow:Show()
        primaryBtn:GetFontString():SetTextColor(0.85, 0.85, 0.85)
        secondaryBtn:GetFontString():SetTextColor(1, 0.85, 0.2)
    else
        primaryBtn.activeGlow:Hide()
        secondaryBtn.activeGlow:Hide()
    end
end

local function RequestSpecSwap(targetGroup)
    if InCombatLockdown() then
        Print("Cannot swap specializations while in combat.")
        return
    end

    local current = GetActiveSpec()
    if current == targetGroup then
        local layoutID = (targetGroup == 1) and SpecCDMSwapDB.primaryLayoutID or SpecCDMSwapDB.secondaryLayoutID
        if layoutID then
            ApplyCDMLayout(layoutID)
        else
            Print("Already in " .. GetSpecLabel(targetGroup) .. " spec (no CDM profile configured).")
        end
        return
    end

    pendingSpecSwap = targetGroup
    local ok = SetActiveSpec(targetGroup)
    if not ok then
        pendingSpecSwap = nil
        Print("Spec swap API is unavailable on this client.")
    end
end

local function SetTooltipAnchor(owner)
    if SpecCDMSwapDB and SpecCDMSwapDB.tooltipMode == "game" and GameTooltip_SetDefaultAnchor then
        GameTooltip_SetDefaultAnchor(GameTooltip, owner)
    else
        GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    end
end

local function CreateSpecButton(parent, label, specGroup)
    local btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(82, 24)
    btn:SetText(label)

    local glow = btn:CreateTexture(nil, "OVERLAY")
    glow:SetAllPoints(btn)
    glow:SetColorTexture(1, 0.82, 0, 0.18)
    glow:Hide()
    btn.activeGlow = glow

    btn:SetScript("OnClick", function()
        RequestSpecSwap(specGroup)
    end)

    btn:SetScript("OnEnter", function(self)
        SetTooltipAnchor(self)
        GameTooltip:AddLine(string.format("%s (Spec %d)", GetSpecLabel(specGroup), specGroup), 1, 0.82, 0)
        local layoutID = specGroup == 1 and SpecCDMSwapDB.primaryLayoutID or SpecCDMSwapDB.secondaryLayoutID
        GameTooltip:AddLine("CDM Profile: " .. GetCDMLayoutNameByID(layoutID), 1, 1, 1)
        GameTooltip:AddLine("Click to swap spec and apply CDM profile.", 0.7, 0.7, 0.7)
        if not SpecCDMSwapDB.locked then
            GameTooltip:AddLine("Drag the bar background to move.", 0.5, 0.8, 1)
        end
        GameTooltip:Show()
    end)

    btn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    return btn
end

local function RefreshDropdownText(dropdown, layoutID)
    if not dropdown then
        return
    end
    UIDropDownMenu_SetText(dropdown, GetCDMLayoutNameByID(layoutID))
end

local function InitLayoutDropdown(dropdown, getFunc, setFunc)
    UIDropDownMenu_SetWidth(dropdown, 220)
    UIDropDownMenu_Initialize(dropdown, function(self, level)
        local layouts = GetCDMLayouts()

        local noneInfo = UIDropDownMenu_CreateInfo()
        noneInfo.text = "None (Do not change)"
        noneInfo.checked = (getFunc() == nil)
        noneInfo.func = function()
            setFunc(nil)
            RefreshDropdownText(dropdown, nil)
        end
        UIDropDownMenu_AddButton(noneInfo, level)

        for _, layout in ipairs(layouts) do
            local info = UIDropDownMenu_CreateInfo()
            info.text = string.format("%s (ID %d)", layout.name, layout.id)
            info.value = layout.id
            info.checked = (getFunc() == layout.id)
            info.func = function()
                setFunc(layout.id)
                RefreshDropdownText(dropdown, layout.id)
            end
            UIDropDownMenu_AddButton(info, level)
        end

        if #layouts == 0 then
            local emptyInfo = UIDropDownMenu_CreateInfo()
            emptyInfo.text = "(No CDM layouts found - open /cdm)"
            emptyInfo.disabled = true
            emptyInfo.notCheckable = true
            UIDropDownMenu_AddButton(emptyInfo, level)
        end
    end)
    RefreshDropdownText(dropdown, getFunc())
end

local function OpenOptionsPanel()
    if Settings and Settings.OpenToCategory and settingsCategoryID then
        Settings.OpenToCategory(settingsCategoryID)
    else
        Print("Blizzard AddOn Options API is unavailable.")
    end
end

local function CreateOptionsCheckbox(parent, name, label, description, getFunc, setFunc)
    local check = CreateFrame("CheckButton", name, parent, "UICheckButtonTemplate")
    local text = check.text or check.Text or _G[name .. "Text"]
    if text then
        text:SetText(label)
        text:SetFontObject("GameFontNormal")
    end

    local desc = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    desc:SetPoint("TOPLEFT", check, "BOTTOMLEFT", 26, 2)
    desc:SetText(description)
    desc:SetTextColor(0.85, 0.85, 0.85)

    check:SetScript("OnClick", function(self)
        setFunc(self:GetChecked() and true or false)
    end)

    check.RefreshValue = function()
        check:SetChecked(getFunc() and true or false)
    end

    return check
end

local function CreateSpecNameBox(parent, defaultText, getFunc, setFunc)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(160, 24)
    box:SetAutoFocus(false)
    box:SetMaxLetters(24)
    box:SetFontObject("ChatFontNormal")

    local function CommitText(self)
        local text = string.trim(self:GetText() or "")
        if text == "" then
            text = defaultText
            self:SetText(text)
        end
        setFunc(text)
        UpdateButtonStates()
    end

    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput then
            local text = string.trim(self:GetText() or "")
            setFunc(text ~= "" and text or defaultText)
            UpdateButtonStates()
        end
    end)
    box:SetScript("OnEnterPressed", function(self)
        CommitText(self)
        self:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText(getFunc())
        self:ClearFocus()
    end)
    box:SetScript("OnEditFocusLost", CommitText)

    return box
end

local function RegisterSettingsPanel()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
        return
    end

    local panel = CreateFrame("Frame", "SpecCDMSwapOptionsPanel", UIParent)

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText("Spec & CDM Swapper")

    local subtitle = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    subtitle:SetText("Rename your Primary/Secondary talents and choose a Cooldown Manager (CDM) profile for each.")

    -- Primary Talents (Spec 1)
    local pHeader = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    pHeader:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", 0, -18)
    pHeader:SetText("Primary Talents (Spec 1)")

    local pNameLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pNameLabel:SetPoint("TOPLEFT", pHeader, "BOTTOMLEFT", 0, -10)
    pNameLabel:SetText("Button Name:")

    local pNameBox = CreateSpecNameBox(panel, DEFAULTS.primaryLabel,
        function() return GetSpecLabel(1) end,
        function(val) SpecCDMSwapDB.primaryLabel = val end
    )
    pNameBox:SetPoint("LEFT", pNameLabel, "RIGHT", 12, 0)

    local pDropLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    pDropLabel:SetPoint("TOPLEFT", pNameLabel, "BOTTOMLEFT", 0, -18)
    pDropLabel:SetText("CDM Profile:")

    local primaryDropdown = CreateFrame("Frame", "SpecCDMSwapOptionsPrimaryDropdown", panel, "UIDropDownMenuTemplate")
    primaryDropdown:SetPoint("LEFT", pDropLabel, "RIGHT", -4, -2)

    -- Secondary Talents (Spec 2)
    local sHeader = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    sHeader:SetPoint("TOPLEFT", pDropLabel, "BOTTOMLEFT", 0, -24)
    sHeader:SetText("Secondary Talents (Spec 2)")

    local sNameLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    sNameLabel:SetPoint("TOPLEFT", sHeader, "BOTTOMLEFT", 0, -10)
    sNameLabel:SetText("Button Name:")

    local sNameBox = CreateSpecNameBox(panel, DEFAULTS.secondaryLabel,
        function() return GetSpecLabel(2) end,
        function(val) SpecCDMSwapDB.secondaryLabel = val end
    )
    sNameBox:SetPoint("LEFT", sNameLabel, "RIGHT", 12, 0)

    local sDropLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    sDropLabel:SetPoint("TOPLEFT", sNameLabel, "BOTTOMLEFT", 0, -18)
    sDropLabel:SetText("CDM Profile:")

    local secondaryDropdown = CreateFrame("Frame", "SpecCDMSwapOptionsSecondaryDropdown", panel, "UIDropDownMenuTemplate")
    secondaryDropdown:SetPoint("LEFT", sDropLabel, "RIGHT", -4, -2)

    -- Checkboxes
    local autoCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsAutoCheck",
        "Auto-apply CDM profile on any spec change",
        "Automatically switch CDM profile even when changing talents outside the SpecCDMSwap bar.",
        function() return SpecCDMSwapDB.applyOnAnySpecChange end,
        function(val) SpecCDMSwapDB.applyOnAnySpecChange = val end
    )
    autoCheck:SetPoint("TOPLEFT", sDropLabel, "BOTTOMLEFT", -4, -24)

    local reloadCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsReloadCheck",
        "Prompt to /reload after CDM switch",
        "Prompts you to reload your UI after changing CDM profiles, which is required before entering combat.",
        function() return SpecCDMSwapDB.promptReloadOnCDMSwitch end,
        function(val) SpecCDMSwapDB.promptReloadOnCDMSwitch = val end
    )
    reloadCheck:SetPoint("TOPLEFT", autoCheck, "BOTTOMLEFT", 0, -20)

    local shownCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsShownCheck",
        "Show spec swap bar",
        "Show the floating spec swap bar on screen.",
        function() return SpecCDMSwapDB.shown end,
        function(val)
            SpecCDMSwapDB.shown = val
            if mainFrame then
                mainFrame:SetShown(val)
            end
        end
    )
    shownCheck:SetPoint("TOPLEFT", reloadCheck, "BOTTOMLEFT", 0, -20)

    local lockCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsLockCheck",
        "Lock bar position",
        "Prevent dragging the floating spec swap bar.",
        function() return SpecCDMSwapDB.locked end,
        function(val) SpecCDMSwapDB.locked = val end
    )
    lockCheck:SetPoint("TOPLEFT", shownCheck, "BOTTOMLEFT", 0, -16)

    local showConfigCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsShowConfigCheck",
        "Show options (*) button",
        "Show the * options button on the spec swap bar (you can always use /scs).",
        function() return SpecCDMSwapDB.showConfigButton ~= false end,
        function(val)
            SpecCDMSwapDB.showConfigButton = val
            UpdateButtonStates()
        end
    )
    showConfigCheck:SetPoint("TOPLEFT", lockCheck, "BOTTOMLEFT", 0, -16)

    local stackCheck = CreateOptionsCheckbox(
        panel,
        "SpecCDMSwapOptionsStackCheck",
        "Stack buttons vertically",
        "Arrange the Primary and Secondary buttons in 2 stacked rows.",
        function() return SpecCDMSwapDB.stackButtons end,
        function(val)
            SpecCDMSwapDB.stackButtons = val
            UpdateButtonStates()
        end
    )
    stackCheck:SetPoint("TOPLEFT", showConfigCheck, "BOTTOMLEFT", 0, -16)

    -- Tooltip position dropdown
    local tooltipLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    tooltipLabel:SetPoint("TOPLEFT", stackCheck, "BOTTOMLEFT", 4, -20)
    tooltipLabel:SetText("Tooltip Position:")

    local tooltipDropdown = CreateFrame("Frame", "SpecCDMSwapOptionsTooltipDropdown", panel, "UIDropDownMenuTemplate")
    tooltipDropdown:SetPoint("LEFT", tooltipLabel, "RIGHT", -4, -2)

    local function RefreshTooltipDropdown()
        local mode = (SpecCDMSwapDB and SpecCDMSwapDB.tooltipMode) or "mouse"
        UIDropDownMenu_SetText(tooltipDropdown, mode == "game" and "Game Default (Like Abilities)" or "At Mouse / Button")
    end

    local function InitTooltipDropdown()
        UIDropDownMenu_SetWidth(tooltipDropdown, 200)
        UIDropDownMenu_Initialize(tooltipDropdown, function(self, level)
            local mouseInfo = UIDropDownMenu_CreateInfo()
            mouseInfo.text = "At Mouse / Button"
            mouseInfo.checked = ((SpecCDMSwapDB.tooltipMode or "mouse") == "mouse")
            mouseInfo.func = function()
                SpecCDMSwapDB.tooltipMode = "mouse"
                RefreshTooltipDropdown()
            end
            UIDropDownMenu_AddButton(mouseInfo, level)

            local gameInfo = UIDropDownMenu_CreateInfo()
            gameInfo.text = "Game Default (Like Abilities)"
            gameInfo.checked = (SpecCDMSwapDB.tooltipMode == "game")
            gameInfo.func = function()
                SpecCDMSwapDB.tooltipMode = "game"
                RefreshTooltipDropdown()
            end
            UIDropDownMenu_AddButton(gameInfo, level)
        end)
        RefreshTooltipDropdown()
    end

    -- Scale controls
    local scaleLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    scaleLabel:SetPoint("TOPLEFT", tooltipLabel, "BOTTOMLEFT", 0, -22)

    local function UpdateScaleLabel()
        scaleLabel:SetText(string.format("Bar Scale: %.0f%%", (SpecCDMSwapDB.scale or 1.0) * 100))
    end

    local scaleDown = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    scaleDown:SetSize(26, 22)
    scaleDown:SetPoint("LEFT", scaleLabel, "RIGHT", 14, 0)
    scaleDown:SetText("-")
    scaleDown:SetScript("OnClick", function()
        SpecCDMSwapDB.scale = math.max(0.7, (SpecCDMSwapDB.scale or 1.0) - 0.1)
        if mainFrame then
            mainFrame:SetScale(SpecCDMSwapDB.scale)
        end
        UpdateScaleLabel()
    end)

    local scaleUp = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    scaleUp:SetSize(26, 22)
    scaleUp:SetPoint("LEFT", scaleDown, "RIGHT", 4, 0)
    scaleUp:SetText("+")
    scaleUp:SetScript("OnClick", function()
        SpecCDMSwapDB.scale = math.min(1.5, (SpecCDMSwapDB.scale or 1.0) + 0.1)
        if mainFrame then
            mainFrame:SetScale(SpecCDMSwapDB.scale)
        end
        UpdateScaleLabel()
    end)

    -- Utility buttons
    local openCdmBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    openCdmBtn:SetSize(110, 24)
    openCdmBtn:SetPoint("TOPLEFT", scaleLabel, "BOTTOMLEFT", 0, -18)
    openCdmBtn:SetText("Open /cdm")
    openCdmBtn:SetScript("OnClick", function()
        if EnsureCooldownViewerLoaded() and CooldownViewerSettings then
            CooldownViewerSettings:SetShown(not CooldownViewerSettings:IsShown())
        else
            Print("CooldownViewerSettings is not available.")
        end
    end)

    local resetPosBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    resetPosBtn:SetSize(120, 24)
    resetPosBtn:SetPoint("LEFT", openCdmBtn, "RIGHT", 10, 0)
    resetPosBtn:SetText("Reset Bar Position")
    resetPosBtn:SetScript("OnClick", function()
        SpecCDMSwapDB.point = DEFAULTS.point
        SpecCDMSwapDB.relativePoint = DEFAULTS.relativePoint
        SpecCDMSwapDB.x = DEFAULTS.x
        SpecCDMSwapDB.y = DEFAULTS.y
        if mainFrame then
            mainFrame:ClearAllPoints()
            mainFrame:SetPoint(DEFAULTS.point, UIParent, DEFAULTS.relativePoint, DEFAULTS.x, DEFAULTS.y)
        end
        Print("Bar position reset.")
    end)

    local resetNamesBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    resetNamesBtn:SetSize(130, 24)
    resetNamesBtn:SetPoint("LEFT", resetPosBtn, "RIGHT", 10, 0)
    resetNamesBtn:SetText("Reset Spec Names")
    resetNamesBtn:SetScript("OnClick", function()
        SpecCDMSwapDB.primaryLabel = DEFAULTS.primaryLabel
        SpecCDMSwapDB.secondaryLabel = DEFAULTS.secondaryLabel
        pNameBox:SetText(DEFAULTS.primaryLabel)
        sNameBox:SetText(DEFAULTS.secondaryLabel)
        UpdateButtonStates()
    end)

    panel:SetScript("OnShow", function()
        pNameBox:SetText(GetSpecLabel(1))
        sNameBox:SetText(GetSpecLabel(2))
        InitLayoutDropdown(primaryDropdown,
            function() return SpecCDMSwapDB.primaryLayoutID end,
            function(id) SpecCDMSwapDB.primaryLayoutID = id end
        )
        InitLayoutDropdown(secondaryDropdown,
            function() return SpecCDMSwapDB.secondaryLayoutID end,
            function(id) SpecCDMSwapDB.secondaryLayoutID = id end
        )
        autoCheck.RefreshValue()
        shownCheck.RefreshValue()
        lockCheck.RefreshValue()
        showConfigCheck.RefreshValue()
        stackCheck.RefreshValue()
        reloadCheck.RefreshValue()
        InitTooltipDropdown()
        UpdateScaleLabel()
    end)

    local category = Settings.RegisterCanvasLayoutCategory(panel, "Spec & CDM Swapper")
    Settings.RegisterAddOnCategory(category)
    settingsCategoryID = category:GetID()
end

local function CreateMainUI()
    mainFrame = CreateFrame("Frame", "SpecCDMSwapFrame", UIParent, BACKDROP_TEMPLATE)
    mainFrame:SetSize(204, 34)
    mainFrame:SetPoint(SpecCDMSwapDB.point, UIParent, SpecCDMSwapDB.relativePoint, SpecCDMSwapDB.x, SpecCDMSwapDB.y)
    mainFrame:SetScale(SpecCDMSwapDB.scale or 1.0)
    mainFrame:SetClampedToScreen(true)
    mainFrame:SetMovable(true)
    mainFrame:EnableMouse(true)
    mainFrame:RegisterForDrag("LeftButton")

    if mainFrame.SetBackdrop then
        mainFrame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        mainFrame:SetBackdropColor(0.08, 0.08, 0.1, 0.85)
        mainFrame:SetBackdropBorderColor(0.45, 0.45, 0.5, 0.9)
    end

    mainFrame:SetScript("OnDragStart", function(self)
        if not SpecCDMSwapDB.locked then
            self:StartMoving()
        end
    end)

    mainFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        SpecCDMSwapDB.point = point
        SpecCDMSwapDB.relativePoint = relativePoint
        SpecCDMSwapDB.x = math.floor(x + 0.5)
        SpecCDMSwapDB.y = math.floor(y + 0.5)
    end)

    primaryBtn = CreateSpecButton(mainFrame, SpecCDMSwapDB.primaryLabel, 1)
    primaryBtn:SetPoint("LEFT", mainFrame, "LEFT", 5, 0)

    secondaryBtn = CreateSpecButton(mainFrame, SpecCDMSwapDB.secondaryLabel, 2)
    secondaryBtn:SetPoint("LEFT", primaryBtn, "RIGHT", 4, 0)

    configBtn = CreateFrame("Button", nil, mainFrame, "UIPanelButtonTemplate")
    configBtn:SetSize(24, 24)
    configBtn:SetPoint("LEFT", secondaryBtn, "RIGHT", 4, 0)
    configBtn:SetText("*")
    configBtn:SetScript("OnClick", OpenOptionsPanel)
    configBtn:SetScript("OnEnter", function(self)
        SetTooltipAnchor(self)
        GameTooltip:AddLine("Spec & CDM Swapper Options", 1, 0.82, 0)
        GameTooltip:AddLine("Click to open Blizzard AddOn Options (/scs).", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    configBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    if not SpecCDMSwapDB.shown then
        mainFrame:Hide()
    end

    UpdateButtonStates()
end

local function HandleSpecChanged()
    local active = GetActiveSpec()
    if lastKnownSpecGroup == nil then
        lastKnownSpecGroup = active
        UpdateButtonStates()
        return
    end
    if active ~= lastKnownSpecGroup then
        lastKnownSpecGroup = active
        UpdateButtonStates()

        if pendingSpecSwap == active or (pendingSpecSwap == nil and SpecCDMSwapDB.applyOnAnySpecChange) then
            pendingSpecSwap = nil
            ApplyConfiguredCDMForSpec(active)
        elseif pendingSpecSwap ~= nil then
            pendingSpecSwap = nil
        end
    else
        UpdateButtonStates()
    end
end

SpecCDMSwap:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        SpecCDMSwapDB = SpecCDMSwapDB or {}
        CopyDefaults(SpecCDMSwapDB, DEFAULTS)
        CreateMainUI()
        RegisterSettingsPanel()
    elseif event == "PLAYER_LOGIN" then
        lastKnownSpecGroup = GetActiveSpec()
        UpdateButtonStates()
    elseif event == "ACTIVE_TALENT_GROUP_CHANGED" or event == "PLAYER_TALENT_UPDATE" then
        HandleSpecChanged()
    end
end)

SLASH_SPECCDMSWAP1 = "/scs"
SLASH_SPECCDMSWAP2 = "/speccdm"
SlashCmdList["SPECCDMSWAP"] = function(msg)
    local cmd = string.lower(string.trim(msg or ""))
    if cmd == "1" or cmd == "primary" then
        RequestSpecSwap(1)
    elseif cmd == "2" or cmd == "secondary" then
        RequestSpecSwap(2)
    elseif cmd == "lock" then
        SpecCDMSwapDB.locked = not SpecCDMSwapDB.locked
        Print("Bar position " .. (SpecCDMSwapDB.locked and "locked." or "unlocked."))
    elseif cmd == "show" then
        SpecCDMSwapDB.shown = true
        mainFrame:Show()
    elseif cmd == "hide" then
        SpecCDMSwapDB.shown = false
        mainFrame:Hide()
    elseif cmd == "reset" then
        SpecCDMSwapDB.point = DEFAULTS.point
        SpecCDMSwapDB.relativePoint = DEFAULTS.relativePoint
        SpecCDMSwapDB.x = DEFAULTS.x
        SpecCDMSwapDB.y = DEFAULTS.y
        mainFrame:ClearAllPoints()
        mainFrame:SetPoint(DEFAULTS.point, UIParent, DEFAULTS.relativePoint, DEFAULTS.x, DEFAULTS.y)
        Print("Position reset.")
    elseif cmd == "cdm" then
        if EnsureCooldownViewerLoaded() and CooldownViewerSettings then
            CooldownViewerSettings:SetShown(not CooldownViewerSettings:IsShown())
        else
            Print("CooldownViewerSettings is not available.")
        end
    elseif string.sub(cmd, 1, 5) == "name1" then
        local newName = string.trim(string.sub(msg or "", 6))
        SpecCDMSwapDB.primaryLabel = (newName ~= "") and newName or DEFAULTS.primaryLabel
        UpdateButtonStates()
        Print("Primary spec name set to: " .. GetSpecLabel(1))
    elseif string.sub(cmd, 1, 5) == "name2" then
        local newName = string.trim(string.sub(msg or "", 6))
        SpecCDMSwapDB.secondaryLabel = (newName ~= "") and newName or DEFAULTS.secondaryLabel
        UpdateButtonStates()
        Print("Secondary spec name set to: " .. GetSpecLabel(2))
    else
        OpenOptionsPanel()
    end
end
