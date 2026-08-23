local _, addonTable = ...

local function Copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do
        result[Copy(key)] = Copy(child)
    end
    return result
end

local function ImportSimpleDurability()
    local db = addonTable.db
    local migrated = db.migrated
    local legacy = SimpleDurabilityLifebloomDB

    if migrated.SimpleDurabilityLifebloomDB or type(legacy) ~= "table" then return end

    if type(legacy.enabled) == "boolean" then
        db.macro.enabled = legacy.enabled
    end
    if type(legacy.macroName) == "string" and legacy.macroName ~= "" then
        db.macro.macroName = legacy.macroName
    end
    if type(legacy.bossFavorites) == "table" then
        db.macro.bossFavorites = Copy(legacy.bossFavorites)
    end
    migrated.SimpleDurabilityLifebloomDB = true
end

addonTable.RegisterEvent("ADDON_LOADED", function(_, loaded)
    if loaded == "SimpleDurability" and addonTable.db then
        ImportSimpleDurability()
    end
end)

addonTable.RegisterEvent("PLAYER_LOGIN", function()
    if addonTable.db then
        ImportSimpleDurability()
    end
end)
