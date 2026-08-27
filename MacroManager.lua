local addonName, addonTable = ...
local C = addonTable.C

------------------------------------------------------------
-- CLASS GATE: Only load on Druids
------------------------------------------------------------
local _, playerClass = UnitClass("player")
if playerClass ~= "DRUID" then return end

------------------------------------------------------------
-- CLASSES WITH ONLY MELEE DPS SPECS (for fallback when spec not cached)
------------------------------------------------------------
local MELEE_ONLY_CLASSES = C.MELEE_ONLY_CLASSES

------------------------------------------------------------
-- MELEE DPS SPEC IDS
------------------------------------------------------------
local MELEE_SPECS = C.MELEE_SPECS
local TANK_SPECS = C.TANK_SPECS
local HEALER_SPECS = C.HEALER_SPECS

------------------------------------------------------------
-- SHARED STATE (accessible to BossFavorites.lua)
------------------------------------------------------------
addonTable.Macro = {}
local LB = addonTable.Macro

LB.currentTarget = nil
LB.macroBody = nil
LB.debugLog = nil

------------------------------------------------------------
-- LOCAL STATE
------------------------------------------------------------
local dirtyFlag = false
local retryCount = 0
local pendingInspectGUID = nil
local initialSetupDone = false
local MAX_RETRIES = 3
local RETRY_DELAY = 2

-- Per-boss favorites (raids): which boss's list is currently in effect, plus
-- Encounter Journal data for the raid instance we're standing in.
local activeBossID = nil     -- journal encounter ID; nil = self-cast in raids
local raidEncounters = nil   -- array of { journalID, dungeonID, name } for the current raid
local bossNameLookup = nil   -- lowercase encounter/creature name -> journalID
local dungeonToJournal = nil -- ENCOUNTER_START encounterID -> journalID

local MACRO_ICON      = "INV_Misc_Lifeblood"
local MACRO_BODY_SELF = "#showtooltip\n/cast [@player] Lifebloom"

------------------------------------------------------------
-- UTILITY
------------------------------------------------------------
local function GetDB()
    return addonTable.db and addonTable.db.macro or C.DEFAULTS.macro
end

local function IsEnabled()
    local db = GetDB()
    return db.enabled ~= false -- default true
end

local function GetMacroName()
    local db = GetDB()
    return db.macroName or "Lifebloom"
end

--- Resolve the favorites list in effect: the active boss's list (raids only).
--- No boss active = no favorites, so raids self-cast.
local function GetFavorites()
    local db = GetDB()
    if activeBossID and db.bossFavorites then
        return db.bossFavorites[activeBossID] or {}
    end
    return {}
end

--- One-time setup / error messages only — routine target changes are silent.
local function ChatNotify(msg)
    addonTable.Print(msg)
end

--- Normalize a player name for comparison (lowercase, strip realm if matching short name)
local function NormalizeName(name)
    if not name then return nil end
    return name:lower()
end

--- Get the favorite index for a unit name (lower = higher priority). Returns nil if not a favorite.
local function GetFavoriteIndex(unitName)
    if not unitName then return nil end
    local nameLower = NormalizeName(unitName)
    -- Also try without realm suffix
    local nameShort = nameLower:match("^([^%-]+)")

    for i, favName in ipairs(GetFavorites()) do
        local favLower = NormalizeName(favName)
        local favShort = favLower:match("^([^%-]+)")
        if nameLower == favLower or nameShort == favShort then
            return i
        end
    end
    return nil
end

------------------------------------------------------------
-- INSTANCE CONTEXT
------------------------------------------------------------
local function GetInstanceContext()
    local _, instanceType = GetInstanceInfo()

    if instanceType == "party" then
        return "dungeon"
    elseif instanceType == "raid" then
        return "raid"
    elseif instanceType == "scenario" then
        return "solo" -- delves, scenarios — self-cast
    elseif IsInRaid() then
        return "raid"
    elseif IsInGroup() then
        local numMembers = GetNumGroupMembers()
        if numMembers > 5 then
            return "raid"
        else
            return "dungeon"
        end
    end

    return "solo"
end

------------------------------------------------------------
-- ENCOUNTER JOURNAL / PER-BOSS FAVORITES
------------------------------------------------------------
--- Rebuild the boss data for the raid instance we're currently inside.
--- Clears everything (including the active boss) when not in a raid.
--- Callers are expected to rescan afterwards.
local function RefreshRaidEncounters()
    raidEncounters, bossNameLookup, dungeonToJournal = nil, nil, nil
    LB.raidEncounters = nil

    local _, instanceType = GetInstanceInfo()
    if instanceType ~= "raid" then
        activeBossID = nil
        LB.activeBossID = nil
        return
    end

    local mapID = C_Map.GetBestMapForUnit("player")
    local journalInstanceID = mapID and EJ_GetInstanceForMap(mapID)
    if (not journalInstanceID or journalInstanceID == 0) and EJ_GetNumTiers then
        -- The EJ database can return nothing until a tier has been selected
        -- once this session. Select the latest tier and retry.
        EJ_SelectTier(EJ_GetNumTiers())
        journalInstanceID = mapID and EJ_GetInstanceForMap(mapID)
    end
    if not journalInstanceID or journalInstanceID == 0 then return end

    raidEncounters, bossNameLookup, dungeonToJournal = {}, {}, {}

    local index = 1
    while true do
        local name, _, journalEncounterID, _, _, _, dungeonEncounterID =
            EJ_GetEncounterInfoByIndex(index, journalInstanceID)
        if not name then break end

        raidEncounters[#raidEncounters + 1] = {
            journalID = journalEncounterID,
            dungeonID = dungeonEncounterID,
            name      = name,
        }
        bossNameLookup[name:lower()] = journalEncounterID
        if dungeonEncounterID then
            dungeonToJournal[dungeonEncounterID] = journalEncounterID
        end

        -- Individual boss creatures too — council-style fights where the unit
        -- you target has a different name than the encounter itself.
        for ci = 1, 9 do
            local _, creatureName = EJ_GetCreatureInfo(ci, journalEncounterID)
            if not creatureName then break end
            local key = creatureName:lower()
            if not bossNameLookup[key] then
                bossNameLookup[key] = journalEncounterID
            end
        end

        index = index + 1
    end

    LB.raidEncounters = raidEncounters
end

LB.RefreshRaidEncounters = RefreshRaidEncounters

local function GetActiveBossName()
    if not (activeBossID and raidEncounters) then return nil end
    for _, enc in ipairs(raidEncounters) do
        if enc.journalID == activeBossID then
            return enc.name
        end
    end
    return nil
end
LB.GetActiveBossName = GetActiveBossName

------------------------------------------------------------
-- UNIT CLASSIFICATION
------------------------------------------------------------
local function GetUnitSpecID(unit)
    if UnitIsUnit(unit, "player") then
        local specIndex = GetSpecialization()
        if specIndex then
            local specID = GetSpecializationInfo(specIndex)
            return specID
        end
        return nil
    end

    -- For group members, use inspection cache
    local specID = GetInspectSpecialization(unit)
    if specID and specID > 0 then
        return specID
    end
    return nil -- not cached yet
end

local function QueueInspect(unit)
    if not unit or UnitIsUnit(unit, "player") or not UnitExists(unit) then
        return false
    end

    if not CanInspect(unit, false) then
        return false
    end

    local guid = UnitGUID(unit)
    if not guid then
        return false
    end

    pendingInspectGUID = guid
    NotifyInspect(unit)
    return true
end

--- Classify a unit's role from spec or assigned role.
--- Does NOT check alive/connected status — use this for macro building.
--- Returns "tank", "healer", "melee_dps", "ranged_dps", or nil.
local function GetUnitRole(unit)
    if not UnitExists(unit) then return nil end

    local specID = GetUnitSpecID(unit)
    if specID then
        if TANK_SPECS[specID] then
            return "tank"
        elseif HEALER_SPECS[specID] then
            return "healer"
        elseif MELEE_SPECS[specID] then
            return "melee_dps"
        else
            return "ranged_dps"
        end
    end

    local role = UnitGroupRolesAssigned(unit)
    if role == "TANK" then
        return "tank"
    elseif role == "HEALER" then
        return "healer"
    elseif role == "DAMAGER" then
        local _, unitClass = UnitClass(unit)
        return MELEE_ONLY_CLASSES[unitClass] and "melee_dps" or "ranged_dps"
    end

    return nil
end

--- Returns "tank", "healer", "melee_dps", "ranged_dps", or nil.
--- Returns nil for dead, offline, or unclassifiable units.
local function ClassifyUnit(unit)
    if not UnitExists(unit) or UnitIsDeadOrGhost(unit) or not UnitIsConnected(unit) then
        return nil
    end
    return GetUnitRole(unit)
end

------------------------------------------------------------
-- GROUP ITERATION
------------------------------------------------------------
local function IterateGroupUnits()
    local units = {}

    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            local unit = "raid" .. i
            if not UnitIsUnit(unit, "player") then
                table.insert(units, unit)
            end
        end
    elseif IsInGroup() then
        for i = 1, GetNumGroupMembers() - 1 do
            table.insert(units, "party" .. i)
        end
    end

    return units
end

------------------------------------------------------------
-- TARGET SELECTION
------------------------------------------------------------
local function GetUnitFullName(unit)
    local name, realm = UnitName(unit)
    if realm and realm ~= "" then
        return name .. "-" .. realm
    end
    return name
end

--- Build a sorted candidate list for a given role category
local function GetCandidates(units, desiredRole)
    local candidates = {}

    for _, unit in ipairs(units) do
        local role = ClassifyUnit(unit)
        if role == desiredRole then
            local fullName = GetUnitFullName(unit)
            local favIndex = GetFavoriteIndex(fullName)
            table.insert(candidates, {
                unit = unit,
                name = fullName,
                favIndex = favIndex or 9999,
            })
        end
    end

    -- Sort by favorite index (lower = higher priority)
    table.sort(candidates, function(a, b)
        return a.favIndex < b.favIndex
    end)

    return candidates
end

--- Like GetCandidates but includes dead players — the macro's nodead condition
--- gates them correctly at cast time, so the fallback chain stays intact mid-fight.
--- Disconnected players are still excluded: exists passes for them in macro
--- conditionals but the cast fails silently without falling through to the next target.
local function GetMacroCandidates(units, desiredRole)
    local candidates = {}
    for _, unit in ipairs(units) do
        if UnitIsConnected(unit) then  -- dead OK; offline breaks the fallback chain
            local role = GetUnitRole(unit)
            if role == desiredRole then
                local fullName = GetUnitFullName(unit)
                local favIndex = GetFavoriteIndex(fullName)
                table.insert(candidates, {
                    unit     = unit,
                    name     = fullName,
                    favIndex = favIndex or 9999,
                })
            end
        end
    end
    table.sort(candidates, function(a, b)
        return a.favIndex < b.favIndex
    end)
    return candidates
end

--- Gather connected favorites in the group regardless of role, sorted by list order.
--- Dead favorites are kept (nodead guards the cast at runtime); offline are excluded
--- because they break the macro fallback chain.
local function GetMacroFavoriteCandidates(units)
    local candidates = {}
    for _, unit in ipairs(units) do
        if UnitIsConnected(unit) then
            local fullName = GetUnitFullName(unit)
            local favIndex = GetFavoriteIndex(fullName)
            if favIndex then
                table.insert(candidates, {
                    unit     = unit,
                    name     = fullName,
                    favIndex = favIndex,
                })
            end
        end
    end
    table.sort(candidates, function(a, b)
        return a.favIndex < b.favIndex
    end)
    return candidates
end

local function FindBestTarget()
    local context = GetInstanceContext()

    if context == "solo" then
        return nil, "player" -- self-cast
    end

    local units = IterateGroupUnits()

    if context == "dungeon" then
        -- Simple: pick the tank
        local tanks = GetCandidates(units, "tank")
        if #tanks > 0 then
            return tanks[1].name, tanks[1].unit
        end
        -- No tank found, self-cast
        return nil, "player"
    end

    -- Raid: use only the active boss's favorites, in list order. An empty
    -- list, no active boss, or no listed player in the group means self-cast.
    local favs = GetMacroFavoriteCandidates(units)
    if #favs > 0 then
        for _, c in ipairs(favs) do
            if not UnitIsDeadOrGhost(c.unit) then
                return c.name, c.unit
            end
        end
        -- Favorites present but all dead — nodead falls the chain through to self
        return nil, "player"
    end

    return nil, "player"
end

------------------------------------------------------------
-- MACRO MANAGEMENT
------------------------------------------------------------
local function EnsureMacroExists()
    local macroName = GetMacroName()
    local index = GetMacroIndexByName(macroName)

    if index and index > 0 then
        return index
    end

    -- Check slot limits before creating
    local numGlobal, numPerChar = GetNumMacros()
    if numPerChar < MAX_CHARACTER_MACROS then
        -- Create as character-specific macro
        local body = MACRO_BODY_SELF
        local newIndex = CreateMacro(macroName, MACRO_ICON, body, true)
        if newIndex then
            ChatNotify("Created macro '" .. macroName .. "' — drag it to your action bar!")
            return newIndex
        end
    elseif numGlobal < MAX_ACCOUNT_MACROS then
        -- Fallback to account-wide
        local body = MACRO_BODY_SELF
        local newIndex = CreateMacro(macroName, MACRO_ICON, body, false)
        if newIndex then
            ChatNotify("Created macro '" .. macroName .. "' (account-wide) — drag it to your action bar!")
            return newIndex
        end
    else
        ChatNotify("|cffff3333Macro slots are full!|r Create a macro named '" .. macroName .. "' manually.")
        return nil
    end
end

--- Build a macro body with a fallback chain of target names.
--- Respects the 255-character macro body limit by truncating the list.
local function BuildMacroBody(targets)
    if not targets or #targets == 0 then
        return MACRO_BODY_SELF
    end

    local prefix    = "#showtooltip\n/cast "
    local suffix    = "[@player] Lifebloom"
    local available = 255 - #prefix - #suffix
    local parts     = {}

    for _, name in ipairs(targets) do
        local chunk = "[@" .. name .. ",nodead]"
        if #chunk > available then break end
        parts[#parts + 1] = chunk
        available = available - #chunk
    end

    if #parts == 0 then return MACRO_BODY_SELF end
    return prefix .. table.concat(parts) .. suffix
end

local function UpdateMacro(allTargets)
    if InCombatLockdown() then
        dirtyFlag = true
        return
    end

    local macroName = GetMacroName()
    local index = GetMacroIndexByName(macroName)
    if not index or index == 0 then
        index = EnsureMacroExists()
        if not index then return end
    end

    local newBody = BuildMacroBody(allTargets)

    -- Check if macro already has the right content
    local _, _, currentBody = GetMacroInfo(index)
    if currentBody and currentBody:trim() == newBody:trim() then
        return -- no change needed
    end

    EditMacro(index, macroName, MACRO_ICON, newBody)
    LB.macroBody = newBody
end

------------------------------------------------------------
-- RESCAN
------------------------------------------------------------
local function RescanGroup()
    if not IsEnabled() then return end
    if InCombatLockdown() then
        dirtyFlag = true
        return
    end

    local targetName, targetUnit = FindBestTarget()
    local groupUnits  = IsInGroup() and IterateGroupUnits() or {}
    local instContext = GetInstanceContext()

    -- Build ordered macro target list.
    -- Dead players are included — nodead guards the cast so the chain falls through.
    -- Disconnected players are excluded — exists passes for them but the cast fails
    -- silently without falling to the next conditional, which would break the chain.
    local allTargets = {}
    local usingFavorites = instContext == "raid" and #GetFavorites() > 0
    if instContext ~= "solo" then
        local function appendRole(role)
            for _, c in ipairs(GetMacroCandidates(groupUnits, role)) do
                allTargets[#allTargets + 1] = c.name
            end
        end
        if instContext == "dungeon" then
            appendRole("tank")
        else -- raid: boss favorites only; otherwise the macro remains self-cast
            local favs = GetMacroFavoriteCandidates(groupUnits)
            if #favs > 0 then
                for _, c in ipairs(favs) do
                    allTargets[#allTargets + 1] = c.name
                end
            end
        end
    end

    -- Check if any specs weren't cached yet
    local hasUncached = false
    local inspectQueued = false
    for _, unit in ipairs(groupUnits) do
        local role = UnitGroupRolesAssigned(unit)
        if role ~= "TANK" and role ~= "HEALER" then
            local specID = GetUnitSpecID(unit)
            if not specID then
                hasUncached = true
                if not inspectQueued then
                    inspectQueued = QueueInspect(unit)
                end
            end
        end
    end

    LB.currentTarget = targetName
    UpdateMacro(allTargets)

    -- Build debug log for the options panel
    do
        -- Quick lookup: name → position in macro chain (1-based), or nil if absent
        local inChain = {}
        for i, name in ipairs(allTargets) do inChain[name] = i end

        -- Roles that are eligible in this context (others are skipped by design)
        local eligibleRoles = instContext == "dungeon" and { tank = true } or {}

        local dbgEntries = {}

        if instContext == "solo" then
            dbgEntries[1] = {
                name   = UnitName("player") or "You",
                role   = GetUnitRole("player"),
                specID = GetUnitSpecID("player"),
                status = "selected",
                detail = "solo — self-cast",
            }
        else
            for _, unit in ipairs(groupUnits) do
                local name   = GetUnitFullName(unit) or UnitName(unit) or unit
                local specID = GetUnitSpecID(unit)
                local role   = GetUnitRole(unit)  -- alive-agnostic
                local fav    = GetFavoriteIndex(name)
                local alive  = UnitExists(unit)
                               and UnitIsConnected(unit)
                               and not UnitIsDeadOrGhost(unit)

                local status, detail
                if name == targetName then
                    status = "selected"
                    detail = fav and ("favorite #" .. fav) or "first in priority bracket"
                elseif inChain[name] then
                    if not alive then
                        status = "dead_in_chain"
                        detail = "dead — nodead guards the cast"
                    else
                        detail = (role and role:gsub("_", " ") or "unknown role")
                            .. (fav and (" (fav #" .. fav .. ")") or "")
                            .. " — chain #" .. inChain[name]
                        status = "in_chain"
                    end
                elseif not UnitIsConnected(unit) then
                    status = "skipped"
                    detail = "offline — excluded (exists passes but cast fails silently)"
                elseif usingFavorites then
                    status = "skipped"
                    detail = fav and "macro full (255-char limit)"
                        or "not on the boss list"
                elseif instContext == "raid" then
                    status = "skipped"
                    detail = "no boss favorites configured — self-cast"
                elseif not role then
                    status = "skipped"
                    detail = not specID and "spec not cached" or "role unassigned"
                elseif role == "healer" then
                    status = "skipped"
                    detail = "healer — not a Lifebloom target"
                elseif not eligibleRoles[role] then
                    status = "skipped"
                    detail = instContext .. ": " .. role:gsub("_", " ") .. " not in priority"
                else
                    status = "skipped"
                    detail = "macro full (255-char limit)"
                end

                dbgEntries[#dbgEntries + 1] = {
                    name   = name,
                    role   = role,
                    specID = specID,
                    status = status,
                    detail = detail,
                }
            end

            if not targetName then
                dbgEntries[#dbgEntries + 1] = {
                    name   = (UnitName("player") or "You") .. " (you)",
                    role   = GetUnitRole("player"),
                    specID = GetUnitSpecID("player"),
                    status = "selected",
                    detail = instContext == "raid"
                        and "default — no available boss favorite"
                        or "fallback — no valid group target",
                }
            end
        end

        LB.debugLog = {
            context   = instContext,
            boss      = GetActiveBossName(),
            winner    = targetName,
            entries   = dbgEntries,
            timestamp = date("%H:%M:%S"),
        }
    end

    -- Retry if we have uncached specs
    if hasUncached and retryCount < MAX_RETRIES then
        retryCount = retryCount + 1
        C_Timer.After(RETRY_DELAY, function()
            if not InCombatLockdown() then
                RescanGroup()
            else
                dirtyFlag = true
            end
        end)
    else
        retryCount = 0
    end
end

-- Expose for LifebloomOptions to call
LB.RescanGroup = RescanGroup

--- Switch the active boss list. nil = no favorites, so raids self-cast.
--- In combat the rescan is deferred to PLAYER_REGEN_ENABLED (so a wipe on the
--- wrong-list first pull self-corrects before the next attempt).
local function SetActiveBoss(journalID)
    if activeBossID == journalID then return end
    activeBossID = journalID
    LB.activeBossID = journalID
    if InCombatLockdown() then
        dirtyFlag = true
    else
        RescanGroup()
    end
end
LB.SetActiveBoss = SetActiveBoss

------------------------------------------------------------
-- EVENT HANDLING
------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5)
    if event == "ADDON_LOADED" and arg1 == addonName then
        local db = GetDB()
        db.bossFavorites = db.bossFavorites or {}
        db.favorites = nil

        -- Defer macro creation and initial scan until player is fully loaded
        eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
        eventFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
        eventFrame:RegisterEvent("INSPECT_READY")
        eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
        eventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
        eventFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
        eventFrame:RegisterEvent("ENCOUNTER_START")
        eventFrame:RegisterEvent("ENCOUNTER_END")

        eventFrame:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Fires on login AND every loading screen — refresh boss data each time,
        -- but only create the macro once.
        C_Timer.After(1, function()
            if not initialSetupDone then
                initialSetupDone = true
                EnsureMacroExists()
            end
            RefreshRaidEncounters()
            RescanGroup()
        end)

    elseif event == "PLAYER_TARGET_CHANGED" then
        -- Pre-pull boss detection: targeting a known boss NPC in a raid
        -- activates its favorites list. Unit names are secret in restricted
        -- combat, where ENCOUNTER_START provides the boss identity instead.
        if bossNameLookup and UnitExists("target") and not UnitIsPlayer("target") then
            local name = UnitName("target")
            if name and not (issecretvalue and issecretvalue(name)) then
                local journalID = bossNameLookup[name:lower()]
                if journalID then
                    SetActiveBoss(journalID)
                end
            end
        end

    elseif event == "ENCOUNTER_START" then
        -- arg1 = dungeonEncounterID, arg2 = encounter name. We're in combat, so
        -- SetActiveBoss defers the rescan — a wipe corrects the macro for re-pulls.
        local journalID = dungeonToJournal and dungeonToJournal[arg1]
        if not journalID and bossNameLookup and arg2 then
            journalID = bossNameLookup[arg2:lower()]
        end
        if journalID then
            SetActiveBoss(journalID)
        end

    elseif event == "ENCOUNTER_END" then
        -- arg5 = success. Boss killed — deactivate until the next boss is
        -- targeted or pulled. Wipes keep the current boss active.
        if arg5 == 1 then
            SetActiveBoss(nil)
        end

    elseif event == "GROUP_ROSTER_UPDATE" then
        retryCount = 0
        RescanGroup()

    elseif event == "INSPECT_READY" then
        if arg1 == pendingInspectGUID then
            pendingInspectGUID = nil
            ClearInspectPlayer()
            retryCount = 0
            RescanGroup()
        end

    elseif event == "PLAYER_REGEN_ENABLED" then
        if dirtyFlag then
            dirtyFlag = false
            retryCount = 0
            RescanGroup()
        end

    elseif event == "ZONE_CHANGED_NEW_AREA" then
        retryCount = 0
        RefreshRaidEncounters()
        RescanGroup()
    end
end)
