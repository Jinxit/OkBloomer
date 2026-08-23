local addonName, addonTable = ...

------------------------------------------------------------
-- CLASS GATE: Only load on Druids
------------------------------------------------------------
local _, playerClass = UnitClass("player")
if playerClass ~= "DRUID" then return end

------------------------------------------------------------
-- REFERENCES
------------------------------------------------------------
local LB = addonTable.Macro

------------------------------------------------------------
-- HELPERS
------------------------------------------------------------
local function GetDB()
    return addonTable.db and addonTable.db.macro or {}
end

local function Print(msg)
    addonTable.Print(msg)
end

local function RescanIfPossible()
    if LB.RescanGroup and not InCombatLockdown() then
        LB.RescanGroup()
    end
end

------------------------------------------------------------
-- FAVORITES LIST EDITOR (shared widget)
------------------------------------------------------------
--- Builds a scrollable favorites list with add box and action buttons.
--- opts:
---   getList()    -> current list table or nil (read-only access)
---   ensureList() -> list table, creating it if needed (nil = editing disabled)
---   describe()   -> string used in chat prints, e.g. "favorites" / "Boss favorites"
---   onChanged()  -> called after any mutation (rescan, refresh displays)
--- Returns the editor frame; call editor.Refresh() to redraw,
--- editor.ClearSelection() to drop the row selection.
local function CreateFavoritesEditor(parent, opts)
    local editor = CreateFrame("Frame", nil, parent)
    editor:SetSize(452, 192)

    local listContainer = CreateFrame("Frame", nil, editor, "BackdropTemplate")
    listContainer:SetSize(260, 160)
    listContainer:SetPoint("TOPLEFT", 0, 0)
    listContainer:SetBackdrop({
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    listContainer:SetBackdropColor(0.05, 0.05, 0.05, 0.8)
    listContainer:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)

    local scrollChild = CreateFrame("Frame", nil, listContainer)
    scrollChild:SetSize(240, 1) -- height set dynamically

    local scrollFrame = CreateFrame("ScrollFrame", nil, listContainer, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 4, -4)
    scrollFrame:SetPoint("BOTTOMRIGHT", -24, 4)
    scrollFrame:SetScrollChild(scrollChild)

    local favRows = {}
    local selectedIndex = nil

    local function Refresh()
        local favs = opts.getList() or {}

        for _, row in ipairs(favRows) do
            row:Hide()
        end

        if selectedIndex and selectedIndex > #favs then
            selectedIndex = nil
        end

        for i, name in ipairs(favs) do
            local row = favRows[i]
            if not row then
                row = CreateFrame("Button", nil, scrollChild)
                row:SetSize(232, 20)
                row:SetHighlightTexture("Interface/QuestFrame/UI-QuestTitleHighlight", "ADD")

                row.indexText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.indexText:SetPoint("LEFT", 4, 0)
                row.indexText:SetWidth(20)
                row.indexText:SetJustifyH("RIGHT")

                row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                row.nameText:SetPoint("LEFT", 30, 0)

                row.bg = row:CreateTexture(nil, "BACKGROUND")
                row.bg:SetAllPoints()
                row.bg:SetColorTexture(0.3, 0.6, 1.0, 0.2)
                row.bg:Hide()

                favRows[i] = row
            end

            row:SetPoint("TOPLEFT", 0, -(i - 1) * 20)
            row.indexText:SetText(i .. ".")
            row.nameText:SetText(name)
            row:Show()

            if selectedIndex == i then
                row.bg:Show()
            else
                row.bg:Hide()
            end

            row:SetScript("OnClick", function()
                if selectedIndex == i then
                    selectedIndex = nil
                else
                    selectedIndex = i
                end
                Refresh()
            end)
        end

        scrollChild:SetHeight(math.max(1, #favs * 20))
    end

    local function Changed()
        Refresh()
        if opts.onChanged then opts.onChanged() end
    end

    -- Add player editbox + button
    local addBox = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
    addBox:SetSize(160, 22)
    addBox:SetPoint("TOPLEFT", listContainer, "BOTTOMLEFT", 4, -8)
    addBox:SetAutoFocus(false)
    addBox:SetMaxLetters(48)

    local addBoxPlaceholder = addBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    addBoxPlaceholder:SetPoint("LEFT", 4, 0)
    addBoxPlaceholder:SetText("Player name...")
    addBox:SetScript("OnTextChanged", function(self)
        if self:GetText() == "" then
            addBoxPlaceholder:Show()
        else
            addBoxPlaceholder:Hide()
        end
    end)

    local function DoAddFavorite()
        local name = addBox:GetText():trim()
        if name == "" then return end

        local favs = opts.ensureList()
        if not favs then return end

        for _, existing in ipairs(favs) do
            if existing:lower() == name:lower() then
                Print("|cffffffff" .. name .. "|r is already in " .. opts.describe() .. ".")
                return
            end
        end

        table.insert(favs, name)
        addBox:SetText("")
        addBox:ClearFocus()
        Changed()
        Print("Added |cff00ff00" .. name .. "|r to " .. opts.describe() .. ".")
    end

    addBox:SetScript("OnEnterPressed", DoAddFavorite)
    addBox:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)

    local addBtn = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    addBtn:SetSize(60, 22)
    addBtn:SetPoint("LEFT", addBox, "RIGHT", 4, 0)
    addBtn:SetText("Add")
    addBtn:SetScript("OnClick", DoAddFavorite)

    -- Action buttons (right side of list)
    local btnWidth, btnHeight, btnGap = 80, 22, 4

    local moveUpBtn = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    moveUpBtn:SetSize(btnWidth, btnHeight)
    moveUpBtn:SetPoint("TOPLEFT", listContainer, "TOPRIGHT", 8, 0)
    moveUpBtn:SetText("Move Up")
    moveUpBtn:SetScript("OnClick", function()
        local favs = opts.getList()
        if not favs or not selectedIndex or selectedIndex <= 1 then return end
        favs[selectedIndex], favs[selectedIndex - 1] = favs[selectedIndex - 1], favs[selectedIndex]
        selectedIndex = selectedIndex - 1
        Changed()
    end)

    local moveDownBtn = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    moveDownBtn:SetSize(btnWidth, btnHeight)
    moveDownBtn:SetPoint("TOPLEFT", moveUpBtn, "BOTTOMLEFT", 0, -btnGap)
    moveDownBtn:SetText("Move Down")
    moveDownBtn:SetScript("OnClick", function()
        local favs = opts.getList()
        if not favs or not selectedIndex or selectedIndex >= #favs then return end
        favs[selectedIndex], favs[selectedIndex + 1] = favs[selectedIndex + 1], favs[selectedIndex]
        selectedIndex = selectedIndex + 1
        Changed()
    end)

    local removeBtn = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    removeBtn:SetSize(btnWidth, btnHeight)
    removeBtn:SetPoint("TOPLEFT", moveDownBtn, "BOTTOMLEFT", 0, -btnGap * 3)
    removeBtn:SetText("Remove")
    removeBtn:SetScript("OnClick", function()
        local favs = opts.getList()
        if not favs or not selectedIndex or not favs[selectedIndex] then return end
        local removed = favs[selectedIndex]
        table.remove(favs, selectedIndex)
        if selectedIndex > #favs then
            selectedIndex = #favs > 0 and #favs or nil
        end
        Changed()
        Print("Removed |cffff3333" .. removed .. "|r from " .. opts.describe() .. ".")
    end)

    local clearBtn = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    clearBtn:SetSize(btnWidth, btnHeight)
    clearBtn:SetPoint("TOPLEFT", removeBtn, "BOTTOMLEFT", 0, -btnGap)
    clearBtn:SetText("Clear All")
    clearBtn:SetScript("OnClick", function()
        local favs = opts.getList()
        if not favs then return end
        wipe(favs) -- keep table identity — bossFavorites[id] references stay valid
        selectedIndex = nil
        Changed()
        Print(opts.describe():sub(1, 1):upper() .. opts.describe():sub(2) .. " cleared.")
    end)

    editor.Refresh = Refresh
    editor.ClearSelection = function()
        selectedIndex = nil
    end

    return editor
end

------------------------------------------------------------
-- OPTIONS PANEL (Settings API - Canvas Layout)
------------------------------------------------------------
local panelRegistered = false
local macroCategoryID

local function BuildOptionsPanel()
    if panelRegistered then return end
    local parent = addonTable.Settings.GetCategory()
    if not parent then return end
    panelRegistered = true
    local RefreshDebugList  -- forward declaration; defined in debug section below
    local RefreshBossTabs   -- forward declaration; defined in boss section below

    local canvas = CreateFrame("Frame")
    canvas:SetSize(600, 820)

    -- The panel is taller than the settings viewport — wrap everything in a
    -- scroll frame and parent all content to its scroll child.
    local canvasScroll = CreateFrame("ScrollFrame", nil, canvas, "UIPanelScrollFrameTemplate")
    canvasScroll:SetPoint("TOPLEFT", 0, -4)
    canvasScroll:SetPoint("BOTTOMRIGHT", -28, 4)

    local content = CreateFrame("Frame", nil, canvasScroll)
    content:SetSize(560, 1020)
    canvasScroll:SetScrollChild(content)

    local db = GetDB()

    -- Title
    local title = content:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -12)
    title:SetText("Lifebloom Auto-Target")

    local subtitle = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    subtitle:SetText("Automatically picks the best Lifebloom target and updates your macro.")

    ------------------------------------------------------------
    -- ENABLED CHECKBOX
    ------------------------------------------------------------
    local enabledCheck = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
    enabledCheck:SetPoint("TOPLEFT", subtitle, "BOTTOMLEFT", -2, -16)
    enabledCheck.text:SetText("Enable Lifebloom auto-targeting")
    enabledCheck:SetChecked(db.enabled ~= false)
    enabledCheck:SetScript("OnClick", function(self)
        GetDB().enabled = self:GetChecked() and true or false
        if self:GetChecked() then
            RescanIfPossible()
        end
    end)

    ------------------------------------------------------------
    -- MACRO NAME
    ------------------------------------------------------------
    local macroLabel = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    macroLabel:SetPoint("TOPLEFT", enabledCheck, "BOTTOMLEFT", 2, -16)
    macroLabel:SetText("Macro name:")

    local macroEditBox = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
    macroEditBox:SetSize(150, 22)
    macroEditBox:SetPoint("LEFT", macroLabel, "RIGHT", 8, 0)
    macroEditBox:SetAutoFocus(false)
    macroEditBox:SetMaxLetters(32)
    macroEditBox:SetText(db.macroName or "Lifebloom")
    macroEditBox:SetScript("OnEnterPressed", function(self)
        local val = self:GetText():trim()
        if val ~= "" then
            GetDB().macroName = val
            Print("Macro name set to: |cffffffff" .. val .. "|r")
            RescanIfPossible()
        end
        self:ClearFocus()
    end)
    macroEditBox:SetScript("OnEscapePressed", function(self)
        self:SetText(GetDB().macroName or "Lifebloom")
        self:ClearFocus()
    end)

    local macroHint = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    macroHint:SetPoint("TOPLEFT", macroLabel, "BOTTOMLEFT", 0, -4)
    macroHint:SetText("Press Enter to apply. The addon creates/updates a macro with this name.")
    macroHint:SetTextColor(0.5, 0.5, 0.5)

    ------------------------------------------------------------
    -- CURRENT TARGET DISPLAY
    ------------------------------------------------------------
    local targetLabel = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    targetLabel:SetPoint("TOPLEFT", macroHint, "BOTTOMLEFT", 0, -16)
    targetLabel:SetText("Current target:")

    local targetValue = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    targetValue:SetPoint("LEFT", targetLabel, "RIGHT", 8, 0)

    local function RefreshTargetDisplay()
        if LB.currentTarget then
            targetValue:SetText("|cff00ff00" .. LB.currentTarget .. "|r")
        else
            targetValue:SetText("|cff00ff00self|r")
        end
    end
    RefreshTargetDisplay()

    local rescanBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    rescanBtn:SetSize(80, 22)
    rescanBtn:SetPoint("LEFT", targetValue, "RIGHT", 12, 0)
    rescanBtn:SetText("Rescan")
    rescanBtn:SetScript("OnClick", function()
        if InCombatLockdown() then
            Print("Cannot rescan during combat.")
            return
        end
        if LB.RefreshRaidEncounters then LB.RefreshRaidEncounters() end
        RescanIfPossible()
        RefreshTargetDisplay()
        if RefreshBossTabs then RefreshBossTabs() end
        if RefreshDebugList then RefreshDebugList() end
    end)

    ------------------------------------------------------------
    -- PRIORITY INFO
    ------------------------------------------------------------
    local priorityHeader = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    priorityHeader:SetPoint("TOPLEFT", targetLabel, "BOTTOMLEFT", 0, -20)
    priorityHeader:SetText("Target priority:")

    local priorityText = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    priorityText:SetPoint("TOPLEFT", priorityHeader, "BOTTOMLEFT", 8, -4)
    priorityText:SetText(
        "Dungeons:  Tank\n" ..
        "Raids:  Boss favorites, otherwise self\n" ..
        "A boss list activates when you target that boss or pull it."
    )

    ------------------------------------------------------------
    -- BOSS FAVORITES SECTION (per-boss tabs, current raid only)
    ------------------------------------------------------------
    local bossHeader = content:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    bossHeader:SetPoint("TOPLEFT", priorityText, "BOTTOMLEFT", -8, -20)
    bossHeader:SetText("Boss Favorites")

    local bossDesc = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bossDesc:SetPoint("TOPLEFT", bossHeader, "BOTTOMLEFT", 0, -4)
    bossDesc:SetText("Per-boss lists for the raid you're in. Lists are saved per boss and kept between sessions.")
    bossDesc:SetTextColor(0.5, 0.5, 0.5)

    -- Dynamic-height container: active-boss line, tab strip, editor
    local bossSection = CreateFrame("Frame", nil, content)
    bossSection:SetSize(544, 24)
    bossSection:SetPoint("TOPLEFT", bossDesc, "BOTTOMLEFT", 0, -8)

    local bossEmptyText = bossSection:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bossEmptyText:SetPoint("TOPLEFT", 0, -4)
    bossEmptyText:SetText("Enter a raid instance to see its bosses here.")
    bossEmptyText:SetTextColor(0.6, 0.6, 0.6)

    local activeBossLine = bossSection:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    activeBossLine:SetPoint("TOPLEFT", 0, 0)
    activeBossLine:SetJustifyH("LEFT")

    local tabContainer = CreateFrame("Frame", nil, bossSection)
    tabContainer:SetSize(544, 26)
    tabContainer:SetPoint("TOPLEFT", activeBossLine, "BOTTOMLEFT", 0, -6)

    local tabButtons = {}
    local selectedBossID = nil

    local function GetBossName(journalID)
        local encounters = LB.raidEncounters
        if not (journalID and encounters) then return nil end
        for _, enc in ipairs(encounters) do
            if enc.journalID == journalID then return enc.name end
        end
        return nil
    end

    local bossEditor = CreateFavoritesEditor(bossSection, {
        getList = function()
            local fdb = GetDB()
            return selectedBossID and fdb.bossFavorites
                and fdb.bossFavorites[selectedBossID] or nil
        end,
        ensureList = function()
            if not selectedBossID then return nil end
            local fdb = GetDB()
            fdb.bossFavorites = fdb.bossFavorites or {}
            fdb.bossFavorites[selectedBossID] = fdb.bossFavorites[selectedBossID] or {}
            return fdb.bossFavorites[selectedBossID]
        end,
        describe = function()
            local bossName = GetBossName(selectedBossID)
            return bossName and (bossName .. " favorites") or "boss favorites"
        end,
        onChanged = function()
            RescanIfPossible()
            RefreshTargetDisplay()
        end,
    })
    bossEditor:SetPoint("TOPLEFT", tabContainer, "BOTTOMLEFT", 0, -8)
    bossEditor:Hide()

    RefreshBossTabs = function()
        local encounters = LB.raidEncounters

        for _, btn in ipairs(tabButtons) do
            btn:Hide()
        end

        if not encounters or #encounters == 0 then
            selectedBossID = nil
            bossEmptyText:Show()
            activeBossLine:Hide()
            bossEditor:Hide()
            bossSection:SetHeight(24)
            return
        end

        bossEmptyText:Hide()
        activeBossLine:Show()

        -- Keep the current tab selection if that boss still exists, else first boss
        if not GetBossName(selectedBossID) then
            selectedBossID = encounters[1].journalID
            bossEditor.ClearSelection()
        end

        -- Lay out tab buttons, wrapping into rows as needed
        local x, y, rowH, maxW, gap = 0, 0, 26, 544, 4
        local maxTabW, textPad = 150, 20
        for i, enc in ipairs(encounters) do
            local btn = tabButtons[i]
            if not btn then
                btn = CreateFrame("Button", nil, tabContainer, "UIPanelButtonTemplate")
                btn:SetHeight(22)
                btn:GetFontString():SetWordWrap(false)
                btn:SetScript("OnEnter", function(self)
                    if self.truncated then
                        GameTooltip:SetOwner(self, "ANCHOR_TOP")
                        GameTooltip:SetText(self.fullName, 1, 1, 1)
                        GameTooltip:Show()
                    end
                end)
                btn:SetScript("OnLeave", function()
                    GameTooltip:Hide()
                end)
                tabButtons[i] = btn
            end

            -- Green name = the list currently in effect (auto-detected boss)
            local label = enc.name
            if enc.journalID == LB.activeBossID then
                label = "|cff00ff00" .. label .. "|r"
            end
            btn:SetText(label)
            btn.fullName = enc.name

            -- Measure at natural width, then clamp the fontstring inside the
            -- button so overlong names truncate with an ellipsis
            local fs = btn:GetFontString()
            fs:SetWidth(0)
            local textW = fs:GetStringWidth()
            local w = math.min(maxTabW, math.max(60, textW + textPad))
            btn:SetWidth(w)
            btn.truncated = textW + textPad > maxTabW
            if btn.truncated then
                fs:SetWidth(w - textPad + 6)
            end

            if x + w > maxW then
                x = 0
                y = y + rowH
            end
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", x, -y)
            x = x + w + gap

            if enc.journalID == selectedBossID then
                btn:LockHighlight()
            else
                btn:UnlockHighlight()
            end

            btn.journalID = enc.journalID
            btn:SetScript("OnClick", function(self)
                selectedBossID = self.journalID
                bossEditor.ClearSelection()
                RefreshBossTabs()
            end)
            btn:Show()
        end
        tabContainer:SetHeight(y + rowH)

        local activeName = LB.GetActiveBossName and LB.GetActiveBossName()
        activeBossLine:SetText(activeName
            and ("Active boss: |cff00ff00" .. activeName .. "|r (auto-detected)")
            or "Active boss: |cffaaaaaanone — self-cast|r")

        bossEditor:Show()
        bossEditor.Refresh()

        -- active line (14) + gap (6) + tabs + gap (8) + editor (192)
        bossSection:SetHeight(14 + 6 + tabContainer:GetHeight() + 8 + 192)
    end

    RefreshBossTabs()

    ------------------------------------------------------------
    -- DEBUG SECTION
    ------------------------------------------------------------
    local debugSep = content:CreateTexture(nil, "BACKGROUND")
    debugSep:SetSize(544, 1)
    debugSep:SetPoint("TOPLEFT", bossSection, "BOTTOMLEFT", 0, -20)
    debugSep:SetColorTexture(0.35, 0.35, 0.35, 0.7)

    local debugHeader = content:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    debugHeader:SetPoint("TOPLEFT", debugSep, "BOTTOMLEFT", 0, -10)
    debugHeader:SetText("Last Scan Debug")

    local debugContextLine = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    debugContextLine:SetPoint("TOPLEFT", debugHeader, "BOTTOMLEFT", 0, -4)
    debugContextLine:SetTextColor(0.6, 0.6, 0.6)
    debugContextLine:SetText("No scan data yet.")

    local debugContainer = CreateFrame("Frame", nil, content, "BackdropTemplate")
    debugContainer:SetSize(520, 160)
    debugContainer:SetPoint("TOPLEFT", debugContextLine, "BOTTOMLEFT", 0, -8)
    debugContainer:SetBackdrop({
        bgFile   = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    debugContainer:SetBackdropColor(0.05, 0.05, 0.05, 0.8)
    debugContainer:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)

    local debugScrollChild = CreateFrame("Frame", nil, debugContainer)
    debugScrollChild:SetSize(492, 1)

    local debugScrollFrame = CreateFrame("ScrollFrame", nil, debugContainer, "UIPanelScrollFrameTemplate")
    debugScrollFrame:SetPoint("TOPLEFT", 4, -4)
    debugScrollFrame:SetPoint("BOTTOMRIGHT", -24, 4)
    debugScrollFrame:SetScrollChild(debugScrollChild)

    local debugRows = {}

    local DBG_COLOR = {
        selected      = "|cff00ff00",  -- green:  primary target
        in_chain      = "|cffffff00",  -- yellow: alive, in fallback chain
        dead_in_chain = "|cffaaaaaa",  -- gray:   dead but in chain (nodead guards it)
        skipped       = "|cffff6666",  -- red:    not in chain (healer/offline/full)
    }
    local DBG_PREFIX = {
        selected      = ">> ",
        in_chain      = " · ",
        dead_in_chain = " ~ ",
        skipped       = " x ",
    }
    local ROLE_SHORT = {
        melee_dps  = "Melee",
        ranged_dps = "Ranged",
        tank       = "Tank",
        healer     = "Healer",
    }

    RefreshDebugList = function()
        for _, row in ipairs(debugRows) do
            row:Hide()
        end

        local log = LB.debugLog
        if not log then
            debugContextLine:SetText("No scan data yet. Click Rescan to populate.")
            debugScrollChild:SetHeight(1)
            return
        end

        local ctxLabel = log.context:sub(1,1):upper() .. log.context:sub(2)
        if log.boss then
            ctxLabel = ctxLabel .. " – " .. log.boss
        end
        local winLabel   = log.winner or "self"
        local timeLabel  = log.timestamp and ("   @ " .. log.timestamp) or ""
        debugContextLine:SetText(
            "Context: " .. ctxLabel
            .. "   |cffffffff→|r   winner: |cff00ff00" .. winLabel .. "|r"
            .. timeLabel
        )

        for i, entry in ipairs(log.entries) do
            local row = debugRows[i]
            if not row then
                row = CreateFrame("Frame", nil, debugScrollChild)
                row:SetSize(488, 18)

                row.prefixText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.prefixText:SetPoint("LEFT", 2, 0)
                row.prefixText:SetWidth(28)
                row.prefixText:SetJustifyH("LEFT")

                row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.nameText:SetPoint("LEFT", 34, 0)
                row.nameText:SetWidth(148)
                row.nameText:SetJustifyH("LEFT")

                row.roleText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.roleText:SetPoint("LEFT", 186, 0)
                row.roleText:SetWidth(76)
                row.roleText:SetJustifyH("LEFT")
                row.roleText:SetTextColor(0.7, 0.7, 0.7)

                row.detailText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.detailText:SetPoint("LEFT", 266, 0)
                row.detailText:SetWidth(220)
                row.detailText:SetJustifyH("LEFT")
                row.detailText:SetTextColor(0.6, 0.6, 0.6)

                debugRows[i] = row
            end

            row:SetPoint("TOPLEFT", 0, -(i - 1) * 18)

            local color   = DBG_COLOR[entry.status]  or "|cffcccccc"
            local prefix  = DBG_PREFIX[entry.status] or "   "
            local roleLbl = (entry.role and ROLE_SHORT[entry.role]) or "—"
            local specStr = entry.specID and (" [" .. entry.specID .. "]") or ""

            row.prefixText:SetText(color .. prefix .. "|r")
            row.nameText:SetText(color .. (entry.name or "?") .. "|r")
            row.roleText:SetText(roleLbl .. specStr)
            row.detailText:SetText(entry.detail or "")
            row:Show()
        end

        debugScrollChild:SetHeight(math.max(1, #log.entries * 18))
    end

    RefreshDebugList()

    -- Hook into panel Show to refresh data
    canvas:SetScript("OnShow", function()
        local freshDB = GetDB()
        enabledCheck:SetChecked(freshDB.enabled ~= false)
        macroEditBox:SetText(freshDB.macroName or "Lifebloom")
        if LB.RefreshRaidEncounters and not InCombatLockdown() then
            LB.RefreshRaidEncounters()
        end
        RefreshBossTabs()
        RefreshTargetDisplay()
        RefreshDebugList()
    end)

    local category = Settings.RegisterCanvasLayoutSubcategory(
        parent,
        canvas,
        "Lifebloom Macro"
    )
    macroCategoryID = category:GetID()
end

------------------------------------------------------------
-- INIT: Build panel after ADDON_LOADED
------------------------------------------------------------
addonTable.RegisterEvent("ADDON_LOADED", function(_, loaded)
    if loaded == addonName then BuildOptionsPanel() end
end)

------------------------------------------------------------
-- SLASH COMMAND: /okb macro
------------------------------------------------------------
local function HandleMacroCommand(input)
    local args = {}
    for word in input:gmatch("%S+") do
        table.insert(args, word)
    end

    local cmd = args[1] and args[1]:lower() or "help"

    if cmd == "toggle" then
        local db = GetDB()
        db.enabled = not db.enabled
        if db.enabled then
            Print("Lifebloom auto-target |cff00ff00enabled|r")
            RescanIfPossible()
        else
            Print("Lifebloom auto-target |cffff3333disabled|r")
        end

    elseif cmd == "status" then
        local db = GetDB()
        local enabledStr = db.enabled ~= false and "|cff00ff00enabled|r" or "|cffff3333disabled|r"
        Print("Status: " .. enabledStr)
        Print("Macro name: |cffffffff" .. (db.macroName or "Lifebloom") .. "|r")

        local bossName = LB.GetActiveBossName and LB.GetActiveBossName()
        if bossName then
            Print("Active boss list: |cff00ff00" .. bossName .. "|r")
        end

        if LB.currentTarget then
            Print("Current target: |cff00ff00" .. LB.currentTarget .. "|r")
        else
            Print("Current target: |cff00ff00self|r")
        end

        if LB.macroBody then
            Print("Macro body: |cffffffff" .. LB.macroBody .. "|r")
        end

    elseif cmd == "name" then
        local newName = args[2]
        if not newName then
            Print("Usage: /okb macro name <name>")
            Print("Current macro name: |cffffffff" .. (GetDB().macroName or "Lifebloom") .. "|r")
            return
        end
        local db = GetDB()
        db.macroName = newName
        Print("Macro name set to: |cffffffff" .. newName .. "|r")
        Print("Note: You may need to recreate the macro with the new name.")

    elseif cmd == "boss" then
        local encounters = LB.raidEncounters
        if not encounters or #encounters == 0 then
            Print("No boss data — you need to be inside a raid instance.")
            return
        end

        local sub = args[2]
        if not sub then
            local db = GetDB()
            Print("Bosses in this raid:")
            for i, enc in ipairs(encounters) do
                local list = db.bossFavorites and db.bossFavorites[enc.journalID]
                local count = list and #list or 0
                local marker = (LB.activeBossID == enc.journalID) and " |cff00ff00(active)|r" or ""
                Print("  " .. i .. ". |cffffffff" .. enc.name .. "|r — " .. count .. " favorite(s)" .. marker)
            end
            Print("Use |cffffffff/okb macro boss <name>|r to set active, |cffffffff/okb macro boss clear|r to unset.")
        elseif sub:lower() == "clear" or sub:lower() == "none" then
            LB.SetActiveBoss(nil)
            Print("Active boss cleared — using self-cast.")
        else
            local query = table.concat(args, " ", 2):lower()
            for _, enc in ipairs(encounters) do
                if enc.name:lower():find(query, 1, true) then
                    LB.SetActiveBoss(enc.journalID)
                    Print("Active boss set to |cff00ff00" .. enc.name .. "|r")
                    return
                end
            end
            Print("No boss matching '|cffffffff" .. query .. "|r' in this raid.")
        end

    elseif cmd == "scan" or cmd == "rescan" then
        if InCombatLockdown() then
            Print("Cannot rescan during combat.")
            return
        end
        RescanIfPossible()
        Print("Rescanning group...")

    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        if macroCategoryID then Settings.OpenToCategory(macroCategoryID) end

    elseif cmd == "help" then
        Print("Lifebloom Auto-Target Commands:")
        Print("  |cffffffff/okb macro toggle|r — Enable/disable auto-targeting")
        Print("  |cffffffff/okb macro status|r — Show current settings and target")
        Print("  |cffffffff/okb macro name <name>|r — Set the macro name to update")
        Print("  |cffffffff/okb macro boss [name|clear]|r — Show raid bosses / set the active boss list")
        Print("  |cffffffff/okb macro scan|r — Force a rescan of the group")
        Print("  |cffffffff/okb macro options|r — Open the settings panel")
        Print("")
        Print("Target priority:")
        Print("  Dungeons: Tank")
        Print("  Raids: Boss favorites (any role, list order), otherwise self")
        Print("  Boss lists activate by targeting the boss or on pull; edit them in the options panel.")

    else
        Print("Unknown macro command: " .. cmd .. ". Type |cffffffff/okb macro help|r for usage.")
    end
end

addonTable.RegisterSlash("macro", HandleMacroCommand, "configure the Lifebloom auto-target macro")
