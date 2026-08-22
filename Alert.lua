local addonName, addonTable = ...

local C = addonTable.C
local CDM = addonTable.CDM

local LSM = LibStub("LibSharedMedia-3.0", true)
addonTable.LSM = LSM

local db          -- OkBloomerDB.alert (set on ADDON_LOADED)
local state = "up"    -- "up" | "dropped" | "pandemic"
local forceShow = false

------------------------------------------------------------
-- Frame
------------------------------------------------------------
local frame = CreateFrame("Frame", "OkBloomerAlert", UIParent)
frame:SetSize(600, 100)
local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
local defaultFontPath = fs:GetFont()
fs:SetPoint("CENTER")
fs:SetJustifyH("CENTER")
fs:SetJustifyV("MIDDLE")
frame:Hide()

local function ApplySettings()
    if not db then return end
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", db.posX, db.posY)
    local fontPath = (LSM and LSM:Fetch("font", db.font, true)) or defaultFontPath
    local flags = (db.outline == "NONE") and "" or db.outline
    if not fs:SetFont(fontPath, db.fontSize, flags) then
        fs:SetFont(defaultFontPath, db.fontSize, flags)
    end
    if db.hasShadow then
        fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(2, -2)
    else
        fs:SetShadowColor(0, 0, 0, 0)
    end
end

------------------------------------------------------------
-- Audio
------------------------------------------------------------
local function PlaySoundNamed(name, fallbackSoundKit)
    if name and name ~= "" and LSM then
        local v = LSM:Fetch("sound", name, true)
        if type(v) == "number" then
            local played, handle = PlaySound(v, "Master", false, true)
            if played then return true, handle, true end
        elseif type(v) == "string" and v ~= "" then
            local played, handle = PlaySoundFile(v, "Master")
            if played then return true, handle, false end
        end
    end
    if type(name) == "string" and name:find("\\", 1, true) then
        local played, handle = PlaySoundFile(name, "Master")
        if played then return true, handle, false end
    end
    if fallbackSoundKit then
        local played, handle = PlaySound(fallbackSoundKit, "Master", false, true)
        return played, handle, played and true or false
    end
    return false
end

local function SpeakTTS(e)
    if not (C_VoiceChat and C_VoiceChat.SpeakText) then return end
    local text = (e.ttsText and e.ttsText ~= "") and e.ttsText or e.text
    if not text or text == "" then return end
    local voices = (C_VoiceChat.GetTtsVoices and C_VoiceChat.GetTtsVoices()) or {}
    local voiceID = e.ttsVoice
    if voiceID == nil or voiceID == 0 then voiceID = (voices[1] and voices[1].voiceID) or 0 end
    -- Retail 12.1: SpeakText(voiceID, text, rate, volume, allowOverlap).
    return pcall(C_VoiceChat.SpeakText, voiceID, text, e.ttsRate or 0, e.ttsVolume or 100, false)
end

local function PlayAudio(key)
    local e = db and db.events[key]
    if not e then return end
    if e.type == "SOUND" then
        local played, handle, hasFinishedEvent = PlaySoundNamed(e.sound, e.soundKit or 8959)
        return "SOUND", played, handle, hasFinishedEvent
    elseif e.type == "TTS" then
        return "TTS", SpeakTTS(e)
    end
end

------------------------------------------------------------
-- Display
------------------------------------------------------------
local function Visible() return forceShow or addonTable.GateActive() end

local function Render()
    if not db or not Visible() then frame:Hide(); return end
    local key = (state == "dropped") and "dropped" or (state == "pandemic") and "pandemic" or nil
    local e = key and db.events[key]
    if not e or e.text == "" then frame:Hide(); return end
    local fontPath = (LSM and LSM:Fetch("font", db.font, true)) or defaultFontPath
    local flags = (db.outline == "NONE") and "" or db.outline
    if not fs:SetFont(fontPath, e.fontSize or db.fontSize or 22, flags) then
        fs:SetFont(defaultFontPath, e.fontSize or db.fontSize or 22, flags)
    end
    fs:SetText(e.text)
    local col = e.color or { 1, 1, 1 }
    fs:SetTextColor(col[1], col[2], col[3])
    frame:Show()
end

------------------------------------------------------------
-- Repeating dropped-state audio
------------------------------------------------------------
local repeatGeneration = 0
local waitingSoundHandle
local waitingForTTS = false

local function CancelDroppedRepeat()
    repeatGeneration = repeatGeneration + 1
    waitingSoundHandle = nil
    waitingForTTS = false
end

local function ShouldRepeatDropped()
    local e = db and db.events and db.events.dropped
    return e and e.type ~= "NONE" and e.text ~= "" and state == "dropped" and Visible()
end

local PlayDroppedRepeat

local function ScheduleDroppedRepeat(delay, generation)
    C_Timer.After(delay, function()
        if generation == repeatGeneration and ShouldRepeatDropped() then
            PlayDroppedRepeat(generation)
        end
    end)
end

PlayDroppedRepeat = function(generation)
    if generation ~= repeatGeneration or not ShouldRepeatDropped() then return end
    waitingSoundHandle = nil
    waitingForTTS = false

    local kind, played, handle, hasFinishedEvent = PlayAudio("dropped")
    local delay = math.max(0, tonumber(db.events.dropped.repeatDelay) or 0)
    if kind == "SOUND" and played and hasFinishedEvent and handle then
        waitingSoundHandle = handle
    elseif kind == "TTS" and played then
        waitingForTTS = true
    else
        -- PlaySoundFile cannot request SOUNDKIT_FINISHED. Delay zero uses the
        -- requested two-second fallback so file sounds do not overlap instantly.
        ScheduleDroppedRepeat(delay > 0 and delay or 2, generation)
    end
end

local function StartDroppedRepeat()
    CancelDroppedRepeat()
    if ShouldRepeatDropped() then PlayDroppedRepeat(repeatGeneration) end
end

addonTable.RegisterEvent("SOUNDKIT_FINISHED", function(_, handle)
    if waitingSoundHandle ~= handle then return end
    waitingSoundHandle = nil
    local delay = math.max(0, tonumber(db.events.dropped.repeatDelay) or 0)
    ScheduleDroppedRepeat(delay, repeatGeneration)
end)

addonTable.RegisterEvent("VOICE_CHAT_TTS_PLAYBACK_FINISHED", function()
    if not waitingForTTS then return end
    waitingForTTS = false
    local delay = math.max(0, tonumber(db.events.dropped.repeatDelay) or 0)
    ScheduleDroppedRepeat(delay, repeatGeneration)
end)

addonTable.RegisterEvent("VOICE_CHAT_TTS_PLAYBACK_FAILED", function()
    if not waitingForTTS then return end
    waitingForTTS = false
    local delay = math.max(0, tonumber(db.events.dropped.repeatDelay) or 0)
    ScheduleDroppedRepeat(delay > 0 and delay or 2, repeatGeneration)
end)

--- Set our logical state from the engine's current CDM state (no audio).
local function SyncFromCDM()
    if not CDM.HasFrame() then return end
    if not CDM.IsBloomUp() then state = "dropped"
    elseif CDM.IsPandemic() then state = "pandemic"
    else state = "up" end
    Render()
end

------------------------------------------------------------
-- CDM transitions
------------------------------------------------------------
CDM.On("applied", function()          -- absent → present
    CancelDroppedRepeat(); state = "up"; Render()
end)
CDM.On("pandemicEnter", function()     -- entered the 4.5s window
    CancelDroppedRepeat(); state = "pandemic"; Render()
    if Visible() then PlayAudio("pandemic") end
end)
CDM.On("pandemicLeave", function()     -- refreshed out of the window (or dropped)
    if state == "pandemic" then state = "up"; Render() end
end)
CDM.On("dropped", function()           -- present → completely absent
    state = "dropped"; Render()
    if Visible() then StartDroppedRepeat() end
end)
CDM.On("ready", function()             -- frame (re)discovered
    if Visible() then SyncFromCDM() end
end)

addonTable.OnGateChanged(function(active)
    if active then
        if forceShow then
            Render()
        else
            SyncFromCDM()
            if state == "dropped" then StartDroppedRepeat() end
        end
    else
        CancelDroppedRepeat()
        Render()
    end
end)

------------------------------------------------------------
-- Public surface (for Settings preview + live refresh)
------------------------------------------------------------
addonTable.Alert = {
    ApplySettings = ApplySettings,
    Render = Render,
    PreviewSound = function(name) return PlaySoundNamed(name, 8959) end,
    PreviewEvent = function(key) PlayAudio(key) end,
    ShowPreview = function(key, withAudio)
        if key ~= "dropped" and key ~= "pandemic" then return end
        forceShow = true
        state = key
        Render()
        if withAudio then
            if key == "dropped" then StartDroppedRepeat() else PlayAudio(key) end
        end
    end,
    StopPreview = function()
        CancelDroppedRepeat()
        forceShow = false
        state = "up"
        SyncFromCDM()
        Render()
    end,
    RefreshDroppedRepeat = function()
        if ShouldRepeatDropped() then StartDroppedRepeat() else CancelDroppedRepeat() end
    end,
    SetDevSimulation = function(value)
        CancelDroppedRepeat()
        if value == "off" then
            forceShow = false
            state = "up"
            SyncFromCDM()
        elseif value == "up" then
            forceShow = true
            state = "up"
        elseif value == "pandemic" then
            forceShow = true
            state = "pandemic"
            PlayAudio("pandemic")
        else
            forceShow = true
            state = "dropped"
            StartDroppedRepeat()
        end
        Render()
    end,
}

------------------------------------------------------------
-- Slash: preview / test
------------------------------------------------------------
addonTable.RegisterSlash("test", function(arg)
    arg = (arg or ""):lower()
    if arg == "dropped" or arg == "no" or arg == "nobloom" then
        forceShow = true; state = "dropped"; Render(); StartDroppedRepeat()
    elseif arg == "pandemic" or arg == "bloom" then
        forceShow = true; state = "pandemic"; Render(); PlayAudio("pandemic")
    elseif arg == "off" then
        CancelDroppedRepeat()
        forceShow = false; state = "up"; SyncFromCDM(); Render()
        addonTable.Print("alert test mode OFF")
    else
        forceShow = not forceShow
        addonTable.Print("alert test mode " .. (forceShow and "ON" or "OFF"))
        if forceShow then SyncFromCDM() end
        Render()
    end
end, "preview the alert: /okb test [dropped|pandemic|off]")

------------------------------------------------------------
-- Init
------------------------------------------------------------
addonTable.RegisterEvent("ADDON_LOADED", function(_, loaded)
    if loaded ~= addonName then return end
    db = addonTable.db.alert
    ApplySettings()
end)
