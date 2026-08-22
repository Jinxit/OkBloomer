local addonName, addonTable = ...

local C = addonTable.C

------------------------------------------------------------
-- Print helper
------------------------------------------------------------
local PREFIX = "|cff33ff99OkBloomer|r: "
function addonTable.Print(msg)
    print(PREFIX .. msg)
end

------------------------------------------------------------
-- SavedVariables (lazy deep-merge of defaults; never destructive)
------------------------------------------------------------
local function ApplyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            ApplyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local function InitDB()
    if type(OkBloomerDB) ~= "table" then OkBloomerDB = {} end
    ApplyDefaults(OkBloomerDB, C.DEFAULTS)
    addonTable.db = OkBloomerDB
    return OkBloomerDB
end

------------------------------------------------------------
-- Shared event dispatch
--   RegisterEvent(event, handler)  handler(event, ...)
-- One frame fans out to any number of module handlers.
------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}   -- event -> { handler, ... }

function addonTable.RegisterEvent(event, handler)
    if not handlers[event] then
        handlers[event] = {}
        pcall(eventFrame.RegisterEvent, eventFrame, event)
    end
    table.insert(handlers[event], handler)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for _, handler in ipairs(list) do
        handler(event, ...)
    end
end)

------------------------------------------------------------
-- Gates
--   Resto spec (105)  +  tracked instance (party/raid)  +  combat.
-- The combined gate toggles our own (non-secret) frames. Containers and
-- aura-sound registrations are (re)built out of combat on the sub-gates.
------------------------------------------------------------
local isResto        = false
local inTrackedInst  = false
local inCombat       = false
local gateActive     = false
local devGateOverride = false

local gateCallbacks  = {}   -- fn(active)

function addonTable.IsResto()          return isResto end
function addonTable.InTrackedInstance() return inTrackedInst end
function addonTable.InCombat()         return inCombat end
function addonTable.GateActive()       return gateActive end

--- Register a callback fired whenever the combined gate flips. fn(active).
function addonTable.OnGateChanged(fn)
    table.insert(gateCallbacks, fn)
end

local function ComputeResto()
    if select(2, UnitClass("player")) ~= "DRUID" then return false end
    local specIndex = GetSpecialization()
    local specID = specIndex and GetSpecializationInfo(specIndex)
    return specID == C.RESTO_SPEC_ID
end

local function ComputeTrackedInstance()
    local inInstance, instanceType = IsInInstance()
    return inInstance and (instanceType == "party" or instanceType == "raid")
end

--- Recompute the combined gate; fire callbacks only on a real transition.
local function RefreshGate()
    local active = devGateOverride or (isResto and inTrackedInst and inCombat)
    if active ~= gateActive then
        gateActive = active
        for _, fn in ipairs(gateCallbacks) do
            fn(active)
        end
    end
end

-- Development-only gate override. Dev.lua owns the user-facing command.
function addonTable.SetDevGateOverride(active)
    devGateOverride = active and true or false
    RefreshGate()
end

function addonTable.IsDevGateOverridden()
    return devGateOverride
end

------------------------------------------------------------
-- Blizzard_AuraContainer loader guard
------------------------------------------------------------
function addonTable.LoadAuraContainer()
    if C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then return true end
    local loaded, reason = C_AddOns.LoadAddOn("Blizzard_AuraContainer")
    if not loaded then
        addonTable.Print(("Unable to load Blizzard_AuraContainer: %s"):format(tostring(reason)))
    end
    return loaded
end

------------------------------------------------------------
-- Slash router: /okb <cmd> <args...>
------------------------------------------------------------
local slashHandlers = {}   -- cmd -> { fn = fn(argString), help = "..." }

--- Register a /okb subcommand. fn receives the trailing argument string.
function addonTable.RegisterSlash(cmd, fn, help)
    slashHandlers[cmd:lower()] = { fn = fn, help = help }
end

local function PrintHelp()
    addonTable.Print("commands:")
    local names = {}
    for cmd in pairs(slashHandlers) do names[#names + 1] = cmd end
    table.sort(names)
    for _, cmd in ipairs(names) do
        local h = slashHandlers[cmd]
        print(("  |cffffd700/okb %s|r%s"):format(cmd, h.help and (" — " .. h.help) or ""))
    end
end

SLASH_OKBLOOMER1 = "/okb"
SLASH_OKBLOOMER2 = "/okbloomer"
SlashCmdList["OKBLOOMER"] = function(msg)
    msg = msg or ""
    local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()
    if cmd == "" or cmd == "help" then
        PrintHelp()
        return
    end
    local handler = slashHandlers[cmd]
    if handler then
        handler.fn(rest)
    else
        addonTable.Print(("unknown command '%s' — try |cffffd700/okb help|r"):format(cmd))
    end
end

------------------------------------------------------------
-- Status command (also confirms migration import)
------------------------------------------------------------
addonTable.RegisterSlash("status", function()
    addonTable.Print(("Resto=%s  instance=%s  combat=%s  gate=%s")
        :format(tostring(isResto), tostring(inTrackedInst), tostring(inCombat), tostring(gateActive)))
    local mig = addonTable.db and addonTable.db.migrated or {}
    local imported = {}
    for k, v in pairs(mig) do if v then imported[#imported + 1] = k end end
    if #imported > 0 then
        addonTable.Print("migrated: " .. table.concat(imported, ", "))
    else
        addonTable.Print("migrated: (nothing imported)")
    end
end, "show spec/instance/combat/gate state and migration import")

------------------------------------------------------------
-- Bootstrap
------------------------------------------------------------
addonTable.RegisterEvent("ADDON_LOADED", function(_, loaded)
    if loaded ~= addonName then return end
    InitDB()
    if addonTable.OnInit then addonTable.OnInit() end   -- optional hook (Migration runs here)
end)

local function RefreshSpecAndZone()
    isResto = ComputeResto()
    inTrackedInst = ComputeTrackedInstance()
    RefreshGate()
end

addonTable.RegisterEvent("PLAYER_ENTERING_WORLD", RefreshSpecAndZone)
addonTable.RegisterEvent("PLAYER_SPECIALIZATION_CHANGED", RefreshSpecAndZone)
addonTable.RegisterEvent("ZONE_CHANGED_NEW_AREA", RefreshSpecAndZone)

addonTable.RegisterEvent("PLAYER_REGEN_DISABLED", function()
    inCombat = true
    RefreshGate()
end)
addonTable.RegisterEvent("PLAYER_REGEN_ENABLED", function()
    inCombat = false
    RefreshGate()
end)
