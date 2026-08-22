local addonName, addonTable = ...

local C = addonTable.C
local LIFEBLOOM = C.LIFEBLOOM_SPELL_ID

local VIEWER_NAMES = {
    "BuffIconCooldownViewer",
    "BuffBarCooldownViewer",
    "EssentialCooldownViewer",
    "UtilityCooldownViewer",
}

------------------------------------------------------------
-- Public surface
--   CDM.On(event, fn)  event ∈ applied | dropped | pandemicEnter | pandemicLeave | ready
--   CDM.IsBloomUp() / CDM.IsPandemic() / CDM.HasFrame() / CDM.GetFrame()
--
-- `applied` and `dropped` are aggregate presence transitions, not raw native
-- method calls. Refreshing or moving Lifebloom to another target keeps `up`
-- true and emits neither. Refreshing during pandemic emits `pandemicLeave`;
-- `dropped` fires only when Lifebloom is completely absent.
--
-- All state comes from the engine-managed native CDM frame — never a secret
-- aura read. We post-hook whatever lifecycle signals the frame exposes
-- (`hooksecurefunc` on OnAuraInstanceInfoSet/Cleared + Show/HidePandemicStateFrame,
-- and `frame.Cooldown` OnShow/OnHide via HookScript — all legal; SetScript on the
-- aura button itself is not) and recompute state on each, firing our transitions.
------------------------------------------------------------
local CDM = {}
addonTable.CDM = CDM

local callbacks = { applied = {}, dropped = {}, pandemicEnter = {}, pandemicLeave = {}, ready = {} }

function CDM.On(event, fn)
    local list = callbacks[event]
    if list then list[#list + 1] = fn end
end

local function Fire(event)
    for _, fn in ipairs(callbacks[event] or {}) do fn() end
end

local trackedFrame = nil
local warnedMissing = false
local nativePandemic = nil

------------------------------------------------------------
-- Spell identity (read straight off the frame, like ArcUI)
------------------------------------------------------------
local function GetInfo(cooldownID)
    if not (C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo) then return nil end
    local ok, info = pcall(C_CooldownViewer.GetCooldownViewerCooldownInfo, cooldownID)
    return ok and info or nil
end

local function FrameSpellID(frame)
    local ci = frame.cooldownInfo
    if type(ci) == "table" then return ci.overrideSpellID or ci.spellID end
    local id = frame.cooldownID
    if id then
        local info = GetInfo(id)
        if info then return info.overrideSpellID or info.spellID end
    end
    return nil
end

local function InfoIsLifebloom(info)
    if type(info) ~= "table" then return false end
    if info.overrideSpellID == LIFEBLOOM or info.spellID == LIFEBLOOM then return true end
    if type(info.linkedSpellIDs) == "table" then
        for _, spellID in ipairs(info.linkedSpellIDs) do
            if spellID == LIFEBLOOM then return true end
        end
    end
    return false
end

local function FrameIsLifebloom(frame)
    if FrameSpellID(frame) == LIFEBLOOM then return true end
    return frame.cooldownID ~= nil and InfoIsLifebloom(GetInfo(frame.cooldownID))
end

------------------------------------------------------------
-- State queries (engine-driven, secrecy-safe)
------------------------------------------------------------
function CDM.HasFrame() return trackedFrame ~= nil end
function CDM.GetFrame() return trackedFrame end

function CDM.IsBloomUp()
    local f = trackedFrame
    if not f then return false end
    if type(f.IsActive) == "function" then
        local ok, active = pcall(f.IsActive, f)
        if ok and active ~= nil and not (issecretvalue and issecretvalue(active)) then
            return active and true or false
        end
    end
    if f.Cooldown and f.Cooldown:IsShown() then return true end
    local aid = f.auraInstanceID
    if aid ~= nil then
        if issecretvalue and issecretvalue(aid) then return true end
        return aid ~= 0
    end
    return false
end

function CDM.IsPandemic()
    local f = trackedFrame
    if not f then return false end
    -- The native methods are the source of truth. This remains correct even if
    -- another addon hides or replaces Blizzard's PandemicIcon for styling.
    if nativePandemic ~= nil then return nativePandemic end
    local region = f.PandemicStateFrame or f.PandemicIcon
    return (region and region.IsShown and region:IsShown()) or false
end

------------------------------------------------------------
-- Transition detection: recompute on any signal, fire only on change.
------------------------------------------------------------
local curUp, curPandemic = false, false
local pending = false

local function Recompute()
    local up = CDM.IsBloomUp()
    -- Dropping the aura necessarily leaves the pandemic window. Blizzard may
    -- call HidePandemicStateFrame after OnAuraInstanceInfoCleared, so normalize
    -- this before dispatching callbacks to give every consumer one consistent
    -- snapshot for the drop transition.
    if not up then nativePandemic = false end
    local pandemic = up and CDM.IsPandemic() or false
    -- Coalescing native callbacks into state transitions is intentional: CDM
    -- may clear/set its aura binding during a refresh or target swap, but that
    -- must not become a user-visible drop while aggregate presence stays true.
    if up ~= curUp then
        curUp = up
        Fire(up and "applied" or "dropped")
    end
    if pandemic ~= curPandemic then
        curPandemic = pandemic
        Fire(pandemic and "pandemicEnter" or "pandemicLeave")
    end
end

-- Coalesce a burst of signals into one recompute next frame (also lets Blizzard
-- finish its own bind/unbind before we read state).
local function ScheduleRecompute()
    if pending then return end
    pending = true
    C_Timer.After(0, function() pending = false; Recompute() end)
end
CDM.Recompute = ScheduleRecompute

------------------------------------------------------------
-- Discovery. CDM item frames belong to viewer.itemFramePool, but addons such as
-- ArcUI may reparent them away from the viewer. Parent/child traversal is only a
-- fallback; the pool and GetItemContainerFrame are the authoritative paths.
------------------------------------------------------------
local function FindInPool(viewer)
    local pool = viewer.itemFramePool
    if not (pool and type(pool.EnumerateActive) == "function") then return nil end
    for frame in pool:EnumerateActive() do
        if FrameIsLifebloom(frame) then return frame end
    end
    return nil
end

local function FindFrame()
    for _, name in ipairs(VIEWER_NAMES) do
        local viewer = _G[name]
        if viewer then
            local pooled = FindInPool(viewer)
            if pooled then return pooled end

            -- Match the configured cooldown ID first, then nudge Blizzard to
            -- instantiate it. Despite its name, GetItemContainerFrame returns
            -- a container (often the viewer itself), not the CDM item frame.
            -- The newly acquired item must be resolved from itemFramePool.
            if viewer.GetCategory and viewer.GetItemContainerFrame
               and C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCategorySet then
                local ok, ids = pcall(C_CooldownViewer.GetCooldownViewerCategorySet, viewer:GetCategory(), false)
                if ok and type(ids) == "table" then
                    for _, id in ipairs(ids) do
                        if InfoIsLifebloom(GetInfo(id)) then
                            pcall(viewer.GetItemContainerFrame, viewer, id)
                            local acquired = FindInPool(viewer)
                            if acquired then return acquired end
                        end
                    end
                end
            end

            -- Plain Blizzard CDM normally parents item frames to the viewer.
            if viewer.GetChildren then
                for _, child in ipairs({ viewer:GetChildren() }) do
                    if FrameIsLifebloom(child) then return child end
                end
            end
        end
    end
    return nil
end

------------------------------------------------------------
-- Hooking (adaptive + idempotent; recompute on every available signal)
------------------------------------------------------------
local function HookFrame(frame)
    if not frame or frame._okbHooked then return end
    frame._okbHooked = true

    if frame.Cooldown and frame.Cooldown.HookScript then
        frame.Cooldown:HookScript("OnShow", function() if frame == trackedFrame then ScheduleRecompute() end end)
        frame.Cooldown:HookScript("OnHide", function() if frame == trackedFrame then ScheduleRecompute() end end)
        frame.Cooldown:HookScript("OnCooldownDone", function() if frame == trackedFrame then ScheduleRecompute() end end)
    end
    for _, m in ipairs({ "OnAuraInstanceInfoSet", "OnAuraInstanceInfoCleared", "RefreshActive" }) do
        if type(frame[m]) == "function" then
            hooksecurefunc(frame, m, function(self) if self == trackedFrame then ScheduleRecompute() end end)
        end
    end
    if type(frame.ShowPandemicStateFrame) == "function" then
        hooksecurefunc(frame, "ShowPandemicStateFrame", function(self)
            if self == trackedFrame then nativePandemic = true; ScheduleRecompute() end
        end)
    end
    if type(frame.HidePandemicStateFrame) == "function" then
        hooksecurefunc(frame, "HidePandemicStateFrame", function(self)
            if self == trackedFrame then nativePandemic = false; ScheduleRecompute() end
        end)
    end
end

------------------------------------------------------------
-- Re-discovery driver
------------------------------------------------------------
local function Rediscover()
    local frame = FindFrame()
    if frame then
        if frame ~= trackedFrame then
            trackedFrame = frame
            curUp, curPandemic = false, false
            nativePandemic = nil
            HookFrame(frame)
        end
        warnedMissing = false
        Fire("ready")
        ScheduleRecompute()
    else
        trackedFrame = nil
        nativePandemic = nil
        if addonTable.IsResto() and not warnedMissing then
            warnedMissing = true
            addonTable.Print("Lifebloom isn't in your Cooldown Manager tracked buffs — add it "
                .. "(Options → Cooldown Manager → Tracked Buffs) so OkBloomer can alert you.")
        end
    end
end
CDM.Rediscover = Rediscover

local function RediscoverSoon()
    Rediscover()
    for _, delay in ipairs({ 1, 3, 6 }) do
        C_Timer.After(delay, function() if not trackedFrame then Rediscover() end end)
    end
end

addonTable.RegisterEvent("PLAYER_ENTERING_WORLD", RediscoverSoon)
addonTable.RegisterEvent("PLAYER_SPECIALIZATION_CHANGED", RediscoverSoon)
addonTable.RegisterEvent("TRAIT_CONFIG_UPDATED", RediscoverSoon)

------------------------------------------------------------
-- /okb cdm status
------------------------------------------------------------
addonTable.RegisterSlash("cdm", function()
    if trackedFrame then
        addonTable.Print(("CDM Lifebloom frame: found (%s)  up=%s  pandemic=%s")
            :format(trackedFrame:GetName() or tostring(trackedFrame),
                    tostring(CDM.IsBloomUp()), tostring(CDM.IsPandemic())))
    else
        addonTable.Print("CDM Lifebloom frame: NOT found — is Lifebloom in your CDM tracked buffs?")
        Rediscover()
    end
end, "report the tracked CDM Lifebloom frame")
