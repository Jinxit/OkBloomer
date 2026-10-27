-- Run from the repository root: lua5.1 tests/cdm_tracker.lua
-- An optional first argument selects another source checkout for regression checks.
local sourceRoot = arg[1] or "."
local passed, failed = 0, 0

local function Equal(actual, expected, message)
    assert(actual == expected, (message or "unexpected value")
        .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function Test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("PASS " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. ": " .. tostring(err))
    end
end

local function Boot(info, options)
    options = options or {}
    local env = setmetatable({}, { __index = _G })
    env._G = env
    env.SlashCmdList = {}
    env.OkBloomerDB = nil
    local addon, frames, timers, output, sounds = {}, {}, {}, {}, {}
    local instanceType = options.instanceType or "party"

    local function Load(name)
        local chunk = assert(loadfile(sourceRoot .. "/" .. name))
        setfenv(chunk, env)
        chunk("OkBloomer", addon)
    end

    local function Object()
        return {
            SetSize = function() end,
            SetPoint = function() end,
            ClearAllPoints = function() end,
            SetJustifyH = function() end,
            SetJustifyV = function() end,
            SetTextColor = function() end,
            SetShadowColor = function() end,
            SetShadowOffset = function() end,
            SetFont = function() return true end,
            GetFont = function() return "font.ttf", 22, "OUTLINE" end,
            SetText = function(self, text) self.text = text end,
            Show = function(self) self.shown = true end,
            Hide = function(self) self.shown = false end,
            IsShown = function(self) return self.shown == true end,
        }
    end

    env.CreateFrame = function(_, name)
        local frame = Object()
        frame.events = {}
        frame.RegisterEvent = function(self, event) self.events[event] = true end
        frame.SetScript = function(self, event, fn) self[event] = fn end
        frame.CreateFontString = function(self)
            self.fontString = Object()
            return self.fontString
        end
        frames[#frames + 1] = frame
        if name then env[name] = frame end
        return frame
    end
    env.print = function(text) output[#output + 1] = text end
    env.LibStub = function() return nil end
    env.UnitClass = function() return "Druid", "DRUID" end
    env.GetSpecialization = function() return 1 end
    env.GetSpecializationInfo = function() return 105 end
    env.IsInInstance = function() return instanceType ~= "none", instanceType end
    env.GetTime = function() return 1 end
    env.issecretvalue = function() return false end
    env.PlaySound = function(kit)
        sounds[#sounds + 1] = kit
        return true, #sounds
    end
    env.C_Timer = { After = function(delay, fn)
        timers[#timers + 1] = { delay = delay, fn = fn }
    end }
    env.hooksecurefunc = function(object, method, callback)
        local original = object[method]
        object[method] = function(self, ...)
            original(self, ...)
            callback(self, ...)
        end
    end

    -- Captured 12.1.7 BuffBar pool: one empty item and Lifebloom at 9020.
    -- The cooldown ID is deliberately configurable; identity must use spell data.
    local item = {
        cooldownID = options.cooldownID or 9020,
        cooldownInfo = not options.apiOnly and info or nil,
        isActive = false,
        GetName = function() return nil end,
        IsActive = function(self) return self.isActive end,
        RefreshActive = function() end,
        OnAuraInstanceInfoSet = function() end,
        OnAuraInstanceInfoCleared = function() end,
        ShowPandemicStateFrame = function() end,
        HidePandemicStateFrame = function() end,
    }
    local viewer = Object()
    item.GetParent = function() return viewer end
    viewer.GetName = function() return "BuffBarCooldownViewer" end
    viewer.shown = true
    viewer.itemFramePool = { EnumerateActive = function()
        local items, index = { {}, item }, 0
        return function() index = index + 1; return items[index] end
    end }
    viewer.GetCategory = function() return 3 end
    viewer.GetItemContainerFrame = function(self) return self end
    env.BuffBarCooldownViewer = viewer
    env.C_CooldownViewer = {
        GetCooldownViewerCooldownInfo = function(id)
            if id == item.cooldownID then return info end
        end,
        GetCooldownViewerCategorySet = function() return { item.cooldownID } end,
    }

    local function Event(event, ...)
        for _, frame in ipairs(frames) do
            if frame.events[event] then frame:OnEvent(event, ...) end
        end
    end
    local function Flush()
        -- Run next-frame recomputes without advancing delayed rediscovery/audio timers.
        local count = 0
        while true do
            local index
            for i, timer in ipairs(timers) do
                if timer.delay == 0 then index = i; break end
            end
            if not index then return end
            count = count + 1
            assert(count < 100, "unexpected timer loop")
            table.remove(timers, index).fn()
        end
    end

    Load("Constants.lua")
    Load("Core.lua")
    Load("CDMTracker.lua")
    Load("Alert.lua")
    Load("Dev.lua")
    Event("ADDON_LOADED", "OkBloomer")
    Event("PLAYER_ENTERING_WORLD")
    Flush()

    return {
        addon = addon, item = item, env = env, output = output, sounds = sounds,
        event = Event, flush = Flush, alert = env.OkBloomerAlert,
    }
end

for _, spellID in ipairs({ 33763, 1227806 }) do
    for _, apiOnly in ipairs({ false, true }) do
        local id, fromAPI = spellID, apiOnly
        Test("discover " .. id .. (fromAPI and " through API" or " from cached info"), function()
            local h = Boot({ spellID = id, linkedSpellIDs = {} }, { apiOnly = fromAPI })
            Equal(h.addon.CDM.GetFrame(), h.item, "Lifebloom frame")
            Equal(h.addon.C.LIFEBLOOM_SPELL_ID, 33763, "cast spell remains unchanged")
        end)
    end
end

Test("discover tracking aura in overrideSpellID", function()
    local h = Boot({ spellID = 999, overrideSpellID = 1227806 })
    Equal(h.addon.CDM.GetFrame(), h.item)
end)

Test("discover tracking aura in linkedSpellIDs", function()
    local h = Boot({ spellID = 999, linkedSpellIDs = { 888, 1227806 } })
    Equal(h.addon.CDM.GetFrame(), h.item)
end)

Test("discover legacy spell despite a different override", function()
    local h = Boot({ spellID = 33763, overrideSpellID = 999 })
    Equal(h.addon.CDM.GetFrame(), h.item)
end)

Test("recognize spell identity without hardcoding cooldown 9020", function()
    local h = Boot({ spellID = 1227806 }, { cooldownID = 12345 })
    Equal(h.addon.CDM.GetFrame(), h.item)
end)

Test("reject unrelated spell even at cooldown 9020", function()
    local h = Boot({ spellID = 113043, linkedSpellIDs = { 392356 } })
    Equal(h.addon.CDM.HasFrame(), false)
end)

Test("label tracking aura in dev pool and category scans", function()
    local h = Boot({ spellID = 1227806 }, { apiOnly = true })
    h.env.SlashCmdList.OKBLOOMER("dev scan")
    local poolMatch, categoryMatch = false, false
    for _, line in ipairs(h.output) do
        if line:find("spellID=1227806", 1, true) and line:find("LIFEBLOOM", 1, true) then poolMatch = true end
        if line:find("[category] LIFEBLOOM cooldownID=9020", 1, true) then categoryMatch = true end
    end
    Equal(poolMatch, true, "pool scan label")
    Equal(categoryMatch, true, "category scan label")
end)

Test("tracking aura drives text/audio on gain, pandemic, refresh, and drop", function()
    local h = Boot({ spellID = 1227806 })
    Equal(h.addon.CDM.HasFrame(), true)
    Equal(h.alert:IsShown(), false, "out-of-combat visibility")
    Equal(#h.sounds, 0)

    h.event("PLAYER_REGEN_DISABLED")
    Equal(h.addon.GateActive(), true)
    Equal(h.alert.fontString.text, "no bloom")
    Equal(h.alert:IsShown(), true)
    Equal(#h.sounds, 1, "initial missing-bloom sound")

    h.item.isActive = true
    h.item:OnAuraInstanceInfoSet()
    h.item:RefreshActive()
    h.flush()
    Equal(h.alert:IsShown(), false, "gain hides warning")

    h.item:ShowPandemicStateFrame()
    h.flush()
    Equal(h.alert.fontString.text, "bloom")
    Equal(h.alert:IsShown(), true)
    Equal(#h.sounds, 2, "pandemic sound")
    h.item:ShowPandemicStateFrame()
    h.flush()
    Equal(#h.sounds, 2, "unchanged pandemic must not replay audio")

    h.item:OnAuraInstanceInfoCleared()
    h.item:OnAuraInstanceInfoSet()
    h.item:HidePandemicStateFrame()
    h.flush()
    Equal(h.alert:IsShown(), false, "refresh hides pandemic warning")
    Equal(#h.sounds, 2, "refresh must not sound like a drop")

    h.item.isActive = false
    h.item:OnAuraInstanceInfoCleared()
    h.item:HidePandemicStateFrame()
    h.flush()
    Equal(h.alert.fontString.text, "no bloom")
    Equal(h.alert:IsShown(), true)
    Equal(#h.sounds, 3, "drop sound")

    h.event("PLAYER_REGEN_ENABLED")
    Equal(h.alert:IsShown(), false, "combat exit hides warning")
end)

Test("raid combat enables alerts", function()
    local h = Boot({ spellID = 1227806 }, { instanceType = "raid" })
    h.event("PLAYER_REGEN_DISABLED")
    Equal(h.addon.GateActive(), true)
    Equal(h.alert:IsShown(), true)
    Equal(#h.sounds, 1)
end)

Test("open-world combat keeps live alerts gated", function()
    local h = Boot({ spellID = 1227806 }, { instanceType = "none" })
    h.event("PLAYER_REGEN_DISABLED")
    h.item.isActive = true
    h.item:OnAuraInstanceInfoSet()
    h.item:ShowPandemicStateFrame()
    h.flush()
    Equal(h.addon.GateActive(), false)
    Equal(h.alert:IsShown(), false)
    Equal(#h.sounds, 0)
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
