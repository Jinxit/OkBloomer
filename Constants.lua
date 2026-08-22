local _, addonTable = ...

local C = {}
addonTable.C = C

------------------------------------------------------------
-- Spell / spec identity
------------------------------------------------------------
C.LIFEBLOOM_SPELL_ID   = 33763
C.SYMBIOTIC_TALENT_ID  = 474750  -- IsPlayerSpell check (talent slotted)
C.SYMBIOTIC_BUFF_ID    = 474754  -- the buff applied to caster + target
C.RESTO_SPEC_ID        = 105
C.DRUID_CLASS_ID       = 11

C.PANDEMIC_THRESHOLD   = 4.5     -- seconds; Lifebloom refresh window
C.LIFEBLOOM_ICON       = 134206  -- Spell_Nature_Lifebloom (fileID, always available)

------------------------------------------------------------
-- Role spec tables (macro target classification — from LifebloomManager)
------------------------------------------------------------
C.MELEE_ONLY_CLASSES = {
    ROGUE = true, WARRIOR = true, DEATHKNIGHT = true, MONK = true, PALADIN = true,
}

C.MELEE_SPECS = {
    [71]  = true, [72]  = true, -- Warrior: Arms, Fury
    [70]  = true,               -- Paladin: Retribution
    [255] = true,               -- Hunter: Survival
    [259] = true, [260] = true, [261] = true, -- Rogue
    [251] = true, [252] = true, -- DK: Frost, Unholy
    [269] = true,               -- Monk: Windwalker
    [577] = true,               -- DH: Havoc
    [103] = true,               -- Druid: Feral
    [263] = true,               -- Shaman: Enhancement
}

C.TANK_SPECS = {
    [73]  = true, -- Warrior: Protection
    [66]  = true, -- Paladin: Protection
    [250] = true, -- DK: Blood
    [268] = true, -- Monk: Brewmaster
    [104] = true, -- Druid: Guardian
    [581] = true, -- DH: Vengeance
}

C.HEALER_SPECS = {
    [65]   = true, -- Paladin: Holy
    [105]  = true, -- Druid: Restoration
    [256]  = true, [257] = true, -- Priest: Discipline, Holy
    [264]  = true, -- Shaman: Restoration
    [270]  = true, -- Monk: Mistweaver
    [1468] = true, -- Evoker: Preservation
}

------------------------------------------------------------
-- SavedVariables defaults
--   alert     ← BloomerDB
--   tracker   ← LifebloomTrackerDB
--   macro     ← SimpleDurabilityLifebloomDB
--   symbiotic ← SimpleDurabilitySymbioticDB
------------------------------------------------------------
C.DEFAULTS = {
    version = 1,
    dev = false,          -- verification harness inert unless enabled

    -- Center-screen text alert, driven by the native CDM Lifebloom frame's
    -- OnAuraInstanceInfoCleared (fall-off) and ShowPandemicStateFrame (pandemic).
    -- Each event: text always shown (empty string = hidden); audio is one of
    -- NONE / SOUND / TTS (never both). Shared font face/position below.
    alert = {
        font      = "Friz Quadrata TT",
        fontSize  = 22,
        outline   = "OUTLINE",   -- "NONE" | "OUTLINE" | "THICKOUTLINE"
        hasShadow = false,
        posX      = 0,
        posY      = -79,
        events = {
            dropped = {          -- Lifebloom fell off entirely
                type      = "SOUND",   -- "NONE" | "SOUND" | "TTS"
                text      = "no bloom",
                fontSize  = 22,
                color     = { 1.0, 0.0, 0.0 }, -- Bloomer red
                sound     = "Sonar",   -- LSM sound name (Bloomer default)
                soundKit  = 8959,      -- built-in fallback when Sonar is unavailable
                repeatDelay = 0,       -- 0 = replay on finish, or after 2s for file sounds
                ttsText   = "no bloom",
                ttsVoice  = 0,
                ttsRate   = 0,
                ttsVolume = 65,
            },
            pandemic = {         -- entered the 4.5s refresh window
                type      = "SOUND",
                text      = "bloom",
                fontSize  = 22,
                color     = { 1.0, 1.0, 0.6 }, -- Bloomer pale yellow
                sound     = "Sonar",
                soundKit  = 8959,
                ttsText   = "bloom",
                ttsVoice  = 0,
                ttsRate   = 0,
                ttsVolume = 65,
            },
        },
    },

    macro = {
        enabled       = true,
        macroName     = "Lifebloom",
        bossFavorites = {},       -- [journalEncounterID] = { "Name-Realm", ... }
    },

    symbiotic = {
        enabled   = true,
        x         = 0,
        y         = -150,
        iconScale = 1.0,
    },

    migrated = {},                -- flags recording which old DBs were imported
}
