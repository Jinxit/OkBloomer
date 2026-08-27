local addonName, addonTable = ...

local Alert = addonTable.Alert
local LSM = addonTable.LSM

local db
local categoryID
local category
local controls = {}
local sliderSerial = 0

local function ApplyVisuals()
    Alert.ApplySettings()
    Alert.Render()
end

local function MakeLabel(parent, text, template)
    local label = parent:CreateFontString(nil, "ARTWORK", template or "GameFontNormal")
    label:SetText(text)
    label:SetJustifyH("LEFT")
    return label
end

local function MakeEditBox(parent, width, onCommit)
    local edit = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    edit:SetSize(width, 24)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", edit.ClearFocus)
    edit:SetScript("OnEnterPressed", function(self)
        onCommit(self:GetText())
        self:ClearFocus()
    end)
    edit:SetScript("OnEditFocusLost", function(self)
        onCommit(self:GetText())
    end)
    return edit
end

local function MakeSlider(parent, width, low, high, step, formatter, onChange)
    sliderSerial = sliderSerial + 1
    local name = "OkBloomerOptionsSlider" .. sliderSerial
    local slider = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
    slider.Text = slider.Text or _G[name .. "Text"]
    slider.Low = slider.Low or _G[name .. "Low"]
    slider.High = slider.High or _G[name .. "High"]
    slider:SetWidth(width)
    slider:SetMinMaxValues(low, high)
    slider:SetValueStep(step)
    slider:SetObeyStepOnDrag(true)
    slider.Low:SetText(tostring(low))
    slider.High:SetText(tostring(high))
    slider:SetScript("OnValueChanged", function(self, value)
        value = math.floor((value / step) + 0.5) * step
        self.Text:SetText(formatter(value))
        onChange(value)
    end)
    return slider
end

local function MakeDropdown(parent, width, getText, buildMenu)
    local dropdown = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(width)
    dropdown:SetDefaultText("Select")
    -- SetupMenu generates immediately, before MakeDropdown returns to its caller.
    -- Pass the callback's owner so builders never depend on an unassigned local.
    dropdown:SetupMenu(function(owner, rootDescription)
        buildMenu(rootDescription, owner)
    end)
    dropdown.RefreshText = function(self)
        self:OverrideText(getText() or "Select")
    end
    dropdown:RefreshText()
    return dropdown
end

local AUDIO_LABELS = {
    NONE = "None",
    SOUND = "Sound",
    TTS = "Text to speech",
}

local function SoundNames(selected)
    local names, seen = {}, {}
    if LSM then
        for _, name in ipairs(LSM:List("sound") or {}) do
            if type(name) == "string" and name ~= "" and not seen[name] then
                seen[name] = true
                names[#names + 1] = name
            end
        end
    end
    if selected and selected ~= "" and not seen[selected] then names[#names + 1] = selected end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)
    return names
end

local function FontEntries()
    local entries = {}
    if LSM then
        for name, path in pairs(LSM:HashTable("font") or {}) do
            entries[#entries + 1] = { name = name, path = path }
        end
    end
    table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
    return entries
end

local function BuildFontDropdown(parent)
    local dropdown
    dropdown = MakeDropdown(parent, 230,
        function() return db.font or "Friz Quadrata TT" end,
        function(root, owner)
            root:SetScrollMode(300)
            owner.fontPool = owner.fontPool or {}
            for index, entry in ipairs(FontEntries()) do
                local fontIndex = index
                local fontName = entry.name
                local fontPath = entry.path
                local description = root:CreateRadio(fontName,
                    function() return db.font == fontName end,
                    function()
                        db.font = fontName
                        owner:RefreshText()
                        ApplyVisuals()
                    end)
                description:AddInitializer(function(button)
                    local preview = owner.fontPool[fontIndex]
                    if not preview then
                        preview = owner:CreateFontString(nil, "OVERLAY")
                        owner.fontPool[fontIndex] = preview
                    end
                    button.fontString:Hide()
                    preview:SetParent(button)
                    preview:ClearAllPoints()
                    preview:SetPoint("LEFT", button.fontString, "LEFT")
                    if not preview:SetFont(fontPath, 12, "") then
                        preview:SetFont(GameFontNormal:GetFont(), 12, "")
                    end
                    preview:SetText(fontName)
                    preview:Show()
                end)
            end
        end)

    hooksecurefunc(dropdown, "OnMenuClosed", function(self)
        for _, preview in pairs(self.fontPool or {}) do preview:Hide() end
    end)

    local baseRefresh = dropdown.RefreshText
    dropdown.RefreshText = function(self)
        baseRefresh(self)
        local fontPath = LSM and LSM:Fetch("font", db.font, true)
        local textRegion = self.Text or self:GetFontString()
        if fontPath and textRegion then
            local _, size, flags = textRegion:GetFont()
            textRegion:SetFont(fontPath, size or 12, flags or "")
        end
    end
    dropdown:RefreshText()
    return dropdown
end

local function VoiceOptions()
    local options = { { id = 0, name = "System default" } }
    if C_VoiceChat and C_VoiceChat.GetTtsVoices then
        for _, voice in ipairs(C_VoiceChat.GetTtsVoices() or {}) do
            options[#options + 1] = {
                id = voice.voiceID,
                name = voice.name or ("Voice " .. tostring(voice.voiceID)),
            }
        end
    end
    return options
end

local function VoiceName(id)
    for _, voice in ipairs(VoiceOptions()) do
        if voice.id == id then return voice.name end
    end
    return "System default"
end

local function OpenColorPicker(eventKey, button)
    local event = db.events[eventKey]
    local old = { event.color[1], event.color[2], event.color[3] }
    local function SetColor(r, g, b)
        event.color[1], event.color[2], event.color[3] = r, g, b
        button:GetNormalTexture():SetVertexColor(r, g, b)
        ApplyVisuals()
    end
    ColorPickerFrame:SetupColorPickerAndShow({
        r = old[1], g = old[2], b = old[3],
        swatchFunc = function()
            SetColor(ColorPickerFrame:GetColorRGB())
        end,
        cancelFunc = function()
            SetColor(old[1], old[2], old[3])
        end,
    })
end

local function BuildEventColumn(parent, eventKey, title, x)
    local event = db.events[eventKey]
    local column = CreateFrame("Frame", nil, parent)
    column:SetPoint("TOPLEFT", x, -72)
    column:SetSize(320, 500)

    local header = MakeLabel(column, title, "GameFontNormalLarge")
    header:SetPoint("TOPLEFT", 0, 0)

    local textLabel = MakeLabel(column, "Message text")
    textLabel:SetPoint("TOPLEFT", 0, -34)
    local textEdit = MakeEditBox(column, 290, function(value)
        event.text = value
        ApplyVisuals()
    end)
    textEdit:SetPoint("TOPLEFT", 4, -50)
    controls[#controls + 1] = function() textEdit:SetText(event.text or "") end

    local fontSlider = MakeSlider(column, 286, 10, 72, 1,
        function(value) return "Font size: " .. value end,
        function(value) event.fontSize = value; ApplyVisuals() end)
    fontSlider:SetPoint("TOPLEFT", 4, -91)
    controls[#controls + 1] = function() fontSlider:SetValue(event.fontSize or db.fontSize or 22) end

    local colorLabel = MakeLabel(column, "Text color")
    colorLabel:SetPoint("TOPLEFT", 0, -139)
    local colorButton = CreateFrame("Button", nil, column)
    colorButton:SetPoint("LEFT", colorLabel, "RIGHT", 12, 0)
    colorButton:SetSize(42, 20)
    colorButton:SetNormalTexture("Interface\\Buttons\\WHITE8X8")
    colorButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    colorButton:SetScript("OnClick", function(self) OpenColorPicker(eventKey, self) end)
    controls[#controls + 1] = function()
        local c = event.color or { 1, 1, 1 }
        colorButton:GetNormalTexture():SetVertexColor(c[1], c[2], c[3])
    end

    local audioLabel = MakeLabel(column, "Audio")
    audioLabel:SetPoint("TOPLEFT", 0, -174)
    local audioDropdown
    audioDropdown = MakeDropdown(column, 290,
        function() return AUDIO_LABELS[event.type] end,
        function(root)
            for _, value in ipairs({ "NONE", "SOUND", "TTS" }) do
                local mode = value
                root:CreateRadio(AUDIO_LABELS[mode],
                    function() return event.type == mode end,
                    function()
                        event.type = mode
                        audioDropdown:RefreshText()
                        addonTable.Settings.Refresh()
                        Alert.RefreshDroppedRepeat()
                    end)
            end
        end)
    audioDropdown:SetPoint("TOPLEFT", 0, -190)

    local soundGroup = CreateFrame("Frame", nil, column)
    soundGroup:SetPoint("TOPLEFT", 0, -238)
    soundGroup:SetSize(310, 88)
    local soundLabel = MakeLabel(soundGroup, "Sound")
    soundLabel:SetPoint("TOPLEFT", 0, 0)
    local soundDropdown
    soundDropdown = MakeDropdown(soundGroup, 220,
        function() return event.sound or "Sonar" end,
        function(root)
            root:SetScrollMode(260)
            for _, value in ipairs(SoundNames(event.sound)) do
                local sound = value
                root:CreateRadio(sound,
                    function() return event.sound == sound end,
                    function()
                        event.sound = sound
                        soundDropdown:RefreshText()
                        Alert.PreviewSound(sound)
                    end)
            end
        end)
    soundDropdown:SetPoint("TOPLEFT", 0, -17)
    local soundPreview = CreateFrame("Button", nil, soundGroup, "UIPanelButtonTemplate")
    soundPreview:SetSize(76, 24)
    soundPreview:SetPoint("LEFT", soundDropdown, "RIGHT", 6, 0)
    soundPreview:SetText("Preview")
    soundPreview:SetScript("OnClick", function() Alert.PreviewSound(event.sound) end)

    local ttsGroup = CreateFrame("Frame", nil, column)
    ttsGroup:SetPoint("TOPLEFT", 0, -238)
    ttsGroup:SetSize(310, 218)
    local ttsTextLabel = MakeLabel(ttsGroup, "Spoken text")
    ttsTextLabel:SetPoint("TOPLEFT", 0, 0)
    local ttsEdit = MakeEditBox(ttsGroup, 290, function(value) event.ttsText = value end)
    ttsEdit:SetPoint("TOPLEFT", 4, -16)
    controls[#controls + 1] = function() ttsEdit:SetText(event.ttsText or event.text or "") end

    local voiceLabel = MakeLabel(ttsGroup, "Voice")
    voiceLabel:SetPoint("TOPLEFT", 0, -52)
    local voiceDropdown
    voiceDropdown = MakeDropdown(ttsGroup, 290,
        function() return VoiceName(event.ttsVoice or 0) end,
        function(root)
            for _, option in ipairs(VoiceOptions()) do
                local voice = option
                root:CreateRadio(voice.name,
                    function() return (event.ttsVoice or 0) == voice.id end,
                    function()
                        event.ttsVoice = voice.id
                        voiceDropdown:RefreshText()
                    end)
            end
        end)
    voiceDropdown:SetPoint("TOPLEFT", 0, -68)

    local rateSlider = MakeSlider(ttsGroup, 135, -10, 10, 1,
        function(value) return "Rate: " .. value end,
        function(value) event.ttsRate = value end)
    rateSlider:SetPoint("TOPLEFT", 4, -117)
    local volumeSlider = MakeSlider(ttsGroup, 135, 0, 100, 5,
        function(value) return "Volume: " .. value end,
        function(value) event.ttsVolume = value end)
    volumeSlider:SetPoint("TOPLEFT", 158, -117)
    controls[#controls + 1] = function()
        rateSlider:SetValue(event.ttsRate or 0)
        volumeSlider:SetValue(event.ttsVolume or 65)
    end

    local ttsPreview = CreateFrame("Button", nil, ttsGroup, "UIPanelButtonTemplate")
    ttsPreview:SetSize(110, 24)
    ttsPreview:SetPoint("TOPLEFT", 0, -166)
    ttsPreview:SetText("Preview voice")
    ttsPreview:SetScript("OnClick", function() Alert.PreviewEvent(eventKey) end)

    if eventKey == "dropped" then
        local repeatSlider = MakeSlider(column, 286, 0, 30, 0.5,
            function(value)
                if value == 0 then return "Repeat delay: on finish" end
                return ("Repeat delay: %.1fs"):format(value)
            end,
            function(value)
                event.repeatDelay = value
                Alert.RefreshDroppedRepeat()
            end)
        repeatSlider:SetPoint("TOPLEFT", 4, -452)
        controls[#controls + 1] = function() repeatSlider:SetValue(event.repeatDelay or 0) end
    end

    local showText = CreateFrame("Button", nil, column, "UIPanelButtonTemplate")
    showText:SetSize(110, 24)
    showText:SetPoint("TOPLEFT", eventKey == "dropped" and 180 or 0, eventKey == "dropped" and -498 or -455)
    showText:SetText("Show text")
    showText:SetScript("OnClick", function() Alert.ShowPreview(eventKey, false) end)

    controls[#controls + 1] = function()
        audioDropdown:RefreshText()
        soundDropdown:RefreshText()
        voiceDropdown:RefreshText()
        soundGroup:SetShown(event.type == "SOUND")
        ttsGroup:SetShown(event.type == "TTS")
    end
end

local function BuildPanel()
    local panel = CreateFrame("Frame", "OkBloomerSettingsPanel")
    panel.name = "OkBloomer"

    local title = MakeLabel(panel, "OkBloomer", "GameFontNormalHuge")
    title:SetPoint("TOPLEFT", 20, -18)
    local description = MakeLabel(panel, "Configure the two Lifebloom alert messages and their audio.", "GameFontHighlightSmall")
    description:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)

    local fontLabel = MakeLabel(panel, "Font")
    fontLabel:SetPoint("TOPLEFT", 250, -27)
    local fontDropdown = BuildFontDropdown(panel)
    fontDropdown:SetPoint("LEFT", fontLabel, "RIGHT", 8, 0)
    controls[#controls + 1] = function() fontDropdown:RefreshText() end

    local stop = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    stop:SetSize(105, 24)
    stop:SetPoint("TOPRIGHT", -24, -24)
    stop:SetText("Stop preview")
    stop:SetScript("OnClick", Alert.StopPreview)

    BuildEventColumn(panel, "dropped", "No Lifebloom", 24)
    BuildEventColumn(panel, "pandemic", "Pandemic window", 370)

    panel:SetScript("OnShow", function() addonTable.Settings.Refresh() end)
    panel:SetScript("OnHide", Alert.StopPreview)
    return panel
end

addonTable.Settings = {
    Refresh = function()
        for _, refresh in ipairs(controls) do refresh() end
    end,
    Open = function()
        if categoryID then Settings.OpenToCategory(categoryID) end
    end,
    GetCategory = function() return category end,
}

addonTable.RegisterSlash("options", addonTable.Settings.Open, "open configuration")
addonTable.RegisterSlash("config", addonTable.Settings.Open, "open configuration")

addonTable.RegisterEvent("ADDON_LOADED", function(_, loaded)
    if loaded ~= addonName then return end
    db = addonTable.db.alert
    local panel = BuildPanel()
    category = Settings.RegisterCanvasLayoutCategory(panel, "OkBloomer")
    Settings.RegisterAddOnCategory(category)
    categoryID = category:GetID()
end)
