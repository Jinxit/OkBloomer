local _, addonTable = ...

-- ============================================================
-- OkBloomer dev logger — confirms the native CDM hooks fire.
-- Inert until `/okb dev on`. With it on, every CDM transition prints with a
-- timestamp + the current engine state, so we can verify applied / dropped /
-- pandemicEnter / pandemicLeave against a real Lifebloom in combat.
--
--   /okb dev on | off     toggle logging
--   /okb dev secrets      force the secret-sim CVars (test under secrecy)
--   /okb dev status       report the tracked frame + state
--   /okb dev scan         list every CDM item-frame candidate
--   /okb dev combat ...   force the gate + secrets and simulate alert states
-- ============================================================

local CDM = addonTable.CDM
local Alert = addonTable.Alert

local function Say(msg) print("|cffff8800[okb dev]|r " .. msg) end

local function IsOn() return addonTable.db and addonTable.db.dev == true end

local function Log(label)
    if not IsOn() then return end
    Say(("%-14s @%.2f  up=%s pandemic=%s")
        :format(label, GetTime(), tostring(CDM.IsBloomUp()), tostring(CDM.IsPandemic())))
end

CDM.On("applied",        function() Log("APPLIED") end)
CDM.On("dropped",        function() Log("DROPPED") end)
CDM.On("pandemicEnter",  function() Log("PANDEMIC-IN") end)
CDM.On("pandemicLeave",  function() Log("PANDEMIC-OUT") end)
CDM.On("ready",          function() Log("frame ready") end)

local SECRET_CVARS = { "secretAurasForced", "secretSpellcastsForced", "secretUnitIdentityForced" }

local function SetSecrets(enabled)
    local value = enabled and "1" or "0"
    for _, cvar in ipairs(SECRET_CVARS) do
        local ok = pcall(SetCVar, cvar, value)
        Say((ok and "set " or "run |cffffd700/console " .. cvar .. " " .. value .. "|r for ") .. cvar)
    end
end
local VIEWER_NAMES = {
    "BuffIconCooldownViewer",
    "BuffBarCooldownViewer",
    "EssentialCooldownViewer",
    "UtilityCooldownViewer",
}

local function SafeCall(object, method)
    if not object or type(object[method]) ~= "function" then return nil end
    local ok, value = pcall(object[method], object)
    return ok and value or nil
end

local function ValueText(value)
    if value == nil then return "nil" end
    if issecretvalue and issecretvalue(value) then return "<secret>" end
    return tostring(value)
end

local function FrameLabel(frame)
    return ValueText(SafeCall(frame, "GetName") or "<anon>")
end

local function ScanViewer(viewerName, viewer)
    local found, categoryCount = 0, 0
    local reported = {}

    local function SpellIDFor(frame, cooldownID)
        local info = frame and frame.cooldownInfo
        local spellID = type(info) == "table" and (info.overrideSpellID or info.spellID) or nil
        if spellID == nil and cooldownID ~= nil
           and C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo then
            local ok, fetched = pcall(C_CooldownViewer.GetCooldownViewerCooldownInfo, cooldownID)
            if ok and type(fetched) == "table" then
                info = fetched
                spellID = fetched.overrideSpellID or fetched.spellID
            end
        end
        return spellID, info
    end

    local function Report(frame, source, knownID)
        if not frame or reported[frame] then return end
        reported[frame] = true
        found = found + 1
        local cooldownID = frame.cooldownID or knownID
        local spellID, info = SpellIDFor(frame, cooldownID)
        local marker = CDM.InfoIsLifebloom(info) and " |cff44ff44LIFEBLOOM|r" or ""
        local parent = SafeCall(frame, "GetParent")
        Say(("  [%s] %s parent=%s cooldownID=%s spellID=%s active=%s cooldown=%s aura=%s/%s pandemic=%s/%s%s")
            :format(source, FrameLabel(frame), FrameLabel(parent), ValueText(cooldownID), ValueText(spellID),
                ValueText(frame.isActive),
                frame.Cooldown and (frame.Cooldown:IsShown() and "shown" or "hidden") or "nil",
                type(frame.OnAuraInstanceInfoSet), type(frame.OnAuraInstanceInfoCleared),
                type(frame.ShowPandemicStateFrame), type(frame.HidePandemicStateFrame), marker))
    end

    Say(viewerName .. " shown=" .. ValueText(SafeCall(viewer, "IsShown")))

    local pool = viewer.itemFramePool
    if pool and type(pool.EnumerateActive) == "function" then
        for frame in pool:EnumerateActive() do Report(frame, "pool") end
    else
        Say("  itemFramePool unavailable")
    end

    if viewer.GetCategory and viewer.GetItemContainerFrame
       and C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCategorySet then
        local ok, ids = pcall(C_CooldownViewer.GetCooldownViewerCategorySet, viewer:GetCategory(), false)
        if ok and type(ids) == "table" then
            categoryCount = #ids
            for _, cooldownID in ipairs(ids) do
                local _, info = SpellIDFor(nil, cooldownID)
                if CDM.InfoIsLifebloom(info) then
                    Say("  [category] LIFEBLOOM cooldownID=" .. ValueText(cooldownID))
                    pcall(viewer.GetItemContainerFrame, viewer, cooldownID)
                end
            end
            -- GetItemContainerFrame may acquire an item, but returns its
            -- container. Enumerate the pool again for the actual frame.
            if pool and type(pool.EnumerateActive) == "function" then
                for frame in pool:EnumerateActive() do Report(frame, "pool-after-nudge") end
            end
        end
    end

    if type(viewer.GetChildren) == "function" then
        for _, child in ipairs({ viewer:GetChildren() }) do
            if child.cooldownID ~= nil or type(child.cooldownInfo) == "table" then
                Report(child, "child")
            end
        end
    end

    Say(("%s candidates=%d categoryIDs=%d"):format(viewerName, found, categoryCount))
    return found
end

local subcommands = {
    on = function()
        addonTable.db.dev = true
        Say("logging ENABLED — cast Lifebloom in combat and watch for APPLIED / PANDEMIC-IN / DROPPED")
    end,
    off = function() addonTable.db.dev = false; Say("logging disabled") end,
    secrets = function(arg)
        SetSecrets((arg or ""):lower() ~= "off")
    end,
    combat = function(arg)
        local simulated = ((arg or ""):match("^(%S*)") or ""):lower()
        if simulated == "off" then
            Alert.SetDevSimulation("off")
            addonTable.SetDevGateOverride(false)
            SetSecrets(false)
            Say("combat simulation OFF")
            return
        end
        if simulated == "" then simulated = "dropped" end
        if simulated ~= "dropped" and simulated ~= "pandemic"
           and simulated ~= "up" and simulated ~= "live" then
            Say("usage: /okb dev combat [dropped|pandemic|up|live|off]")
            return
        end
        SetSecrets(true)
        if simulated == "live" then
            Alert.SetDevSimulation("off")
            addonTable.SetDevGateOverride(true)
        else
            Alert.SetDevSimulation(simulated)
            addonTable.SetDevGateOverride(true)
        end
        Say("combat simulation ON, state=" .. simulated
            .. (simulated == "dropped" and " (repeating audio active)" or ""))
    end,
    status = function()
        if CDM.HasFrame() then
            Say(("frame FOUND  up=%s  pandemic=%s"):format(tostring(CDM.IsBloomUp()), tostring(CDM.IsPandemic())))
        else
            Say("frame NOT found — add Lifebloom to your CDM tracked buffs, then /okb dev status again")
            CDM.Rediscover()
        end
    end,
    scan = function()
        local total = 0
        for _, viewerName in ipairs(VIEWER_NAMES) do
            local viewer = _G[viewerName]
            if viewer then
                total = total + ScanViewer(viewerName, viewer)
            else
                Say(viewerName .. " not created")
            end
        end
        Say("scan complete: " .. total .. " candidate frame(s)")
    end,
    dump = function()
        local f = CDM.GetFrame()
        if not f then Say("no tracked frame"); return end
        Say("frame = " .. (f.GetName and (f:GetName() or "<anon>") or "?")
            .. "  type=" .. (f.GetObjectType and f:GetObjectType() or "?")
            .. "  shown=" .. tostring(f.IsShown and f:IsShown()))
        for _, m in ipairs({ "OnAuraInstanceInfoSet", "OnAuraInstanceInfoCleared",
                             "ShowPandemicStateFrame", "HidePandemicStateFrame", "IsActive", "RefreshActive" }) do
            Say(("  method %-26s %s"):format(m, type(f[m])))
        end
        if type(f.IsActive) == "function" then
            local ok, v = pcall(f.IsActive, f)
            Say("  IsActive() -> " .. (ok and tostring(v) or "err"))
        end
        local cd = f.Cooldown
        Say("  Cooldown: " .. (cd and ("shown=" .. tostring(cd:IsShown())) or "nil"))
        local aid = f.auraInstanceID
        Say("  auraInstanceID: " .. (aid == nil and "nil"
            or (issecretvalue and issecretvalue(aid)) and "<secret> (present)" or tostring(aid)))
        for _, r in ipairs({ "PandemicIcon", "PandemicStateFrame", "Applications", "Icon" }) do
            local o = f[r]
            Say(("  %-18s %s"):format(r, o == nil and "nil" or (o.IsShown and ("shown=" .. tostring(o:IsShown())) or type(o))))
        end
    end,
}

addonTable.RegisterSlash("dev", function(rest)
    local sub, arg = rest:match("^(%S*)%s*(.-)%s*$")
    sub = (sub or ""):lower()
    if sub == "" or sub == "help" then
        Say("subcommands: on off secrets combat status scan dump — logging is " .. (IsOn() and "|cff44ff44ON|r" or "|cffff4444OFF|r"))
        Say("combat: /okb dev combat [dropped|pandemic|up|live|off]")
        return
    end
    local fn = subcommands[sub]
    if fn then fn(arg) else Say("unknown dev subcommand '" .. sub .. "'") end
end, "CDM hook logger (see /okb dev help)")
