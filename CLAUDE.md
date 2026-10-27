# OkBloomer

A Restoration Druid Lifebloom toolkit for WoW Midnight 12.1, merging three older
addons into one that survives the 12.1 secret-aura restrictions:

- **Bloomer** — big-text "no bloom" / "bloom" expiry alert + sound/TTS.
- **LifebloomTracker** — icon / stacks / duration bar / timer / target tracker frame.
- **SimpleDurability**'s Lifebloom modules — the auto-target macro builder
  (per-boss favorites) and its options.

## Why the old addons broke (and the design that replaces them)

Since 12.0, aura data is **secret** in combat / encounters / M+ / PvP. In 12.0
Lifebloom (33763) was on Blizzard's never-secret whitelist; **12.1 removed
Lifebloom and the other Resto HoTs from that list**
([12.1 API changes](https://warcraft.wiki.gg/wiki/Patch_12.1.0/API_changes)).
`C_UnitAuras.GetAuraDataBySpellName` now returns a fully-secret table in combat —
`expirationTime`, `applications`, `sourceUnit` are all unreadable → silent
failure. `COMBAT_LOG_EVENT_UNFILTERED` was removed in 12.0. There is **no**
sanctioned "show when an aura is missing" binding, no aura macro conditionals,
and the Cooldown Manager cannot track friendly HoTs in 12.1.

**The sanctioned fix** (the same pattern `../paradoxical` uses): Blizzard's
engine-side **`AuraContainer`** (`Blizzard_AuraContainer`) renders secret auras —
spell-ID + player-cast candidate filters, engine-bound stack text, duration bars,
timer text, pandemic regions — and **`C_UnitAuras.AddAuraSound()`** plays sounds
on aura Added / ApplicationsIncreased / Removed. **Lua never reads the secret; the
engine renders it.**

## Settled scope (simplified)

The native CDM already covers self-centric icon/stacks/duration, so OkBloomer does
**not** rebuild a tracker frame. The Lifebloom feature is just:

- **Center-screen text** (Bloomer's look): red **"no bloom"** when no player-cast
  Lifebloom exists anywhere in the group; yellow **"bloom"** during the 4.5s
  pandemic window. **No bar, no icon, no target name, no CastTimer, no Lua aura tracking.**
- **Sounds**: pandemic-entry + fall-off, custom sound files.

Coverage: **whole raid** — one AuraContainer per unit (`player` + `party1‑4` /
`raid1‑40`), each filtered `includeSpellIDs={[33763]=true}, isFromPlayerOrPlayerPet=true`
so only **my** Lifebloom matches (correct even with a second druid). Each button's
occlusion cover sits over the shared center text; any one covering it hides "no bloom".

**FINAL ARCHITECTURE — piggyback the native Cooldown Manager.** The CDM already
tracks the player's Lifebloom **regardless of which ally holds it**, and its item
frame exposes native methods we can legally post-hook (`hooksecurefunc` on a
secret-driven frame is allowed; `SetScript`/`HookScript` on the aura button is NOT —
the engine throws `Cannot be called with secrets due to existing script handlers`).
So we find the CDM Lifebloom frame and hook four native methods — no AuraContainer,
no occlusion, no per-unit code, no cast-tracking, no prediction:

| Moment | Hook (native CDM frame method) | Drives |
|---|---|---|
| absent → present | `hooksecurefunc(frame, "OnAuraInstanceInfoSet")` + state recompute | hide "no bloom" |
| present → completely absent | `hooksecurefunc(frame, "OnAuraInstanceInfoCleared")` + state recompute | show "no bloom" + drop audio |
| entered pandemic (≤4.5s) | `hooksecurefunc(frame, "ShowPandemicStateFrame")` | show "bloom" + pandemic audio |
| left pandemic | `hooksecurefunc(frame, "HidePandemicStateFrame")` | hide "bloom" |

State queries (secrecy-safe): `frame.Cooldown:IsShown()` and `frame.auraInstanceID`
(`issecretvalue`→present). Frame discovery: `_G["BuffIconCooldownViewer"]` (+ BuffBar/
Essential/Utility) → `viewer.itemFramePool:EnumerateActive()` or `viewer:GetCategory()` →
`C_CooldownViewer.GetCooldownViewerCategorySet` → match
`GetCooldownViewerCooldownInfo(id)` → match cast spell `33763` or CDM tracking aura
`1227806` in `spellID`, `overrideSpellID`, or `linkedSpellIDs` → call
`viewer:GetItemContainerFrame(id)` to force acquisition → rescan `itemFramePool`.
`GetItemContainerFrame` returns a container, not the actual item frame.
Do not rely on `viewer:GetChildren()`; UI addons such as ArcUI reparent pooled CDM frames.
Source of the pattern: ArcUI `CDM_Module/ArcUI_FrameActive.lua` + `CDM_Enhance/ArcUI_CDMEnhance.lua`.

The alert is a single center FontString: **"no bloom"** (dropped) / **"bloom"** (pandemic),
each with configurable text, font size, and color, plus a shared font face and position. Audio per event is one of
**NONE / SOUND / TTS** (never both) — TTS works here (`C_VoiceChat.SpeakText`, legal with
secrets) because the CDM hooks give real Lua transitions, unlike `AddAuraSound` (which
never returns to Lua). **Dependency:** Lifebloom must be in the CDM tracked buffs; we
detect the frame and guide the user if it's missing.

While the dropped message remains visible, its selected audio repeats. A repeat delay
of zero waits for the real completion event for sound kits/TTS; SharedMedia file sounds
cannot request that event, so zero falls back to a two-second interval.

Dead ends (all verified impossible/rejected, kept here so they're not retried):
occlusion cover (UX-rejected), script handlers on the aura button (engine-forbidden),
per-unit AuraContainer + `AddAuraSound` (no caster filter / can't be hooked),
`OnPandemic` sound trigger (doesn't exist — `Enum.UnitAuraSoundTrigger` = Added,
ApplicationsIncreased, Removed only), cast-tracking / `CastTimer` (prediction, unneeded now).

Dropped modules vs. the original plan: `Tracker.lua`, `CastTimer.lua`, and the
target-name/role parts of `UnitRoster.lua`/`AuraDisplays.lua`.

### Core mechanisms

- **Occlusion trick** — absence of an aura can't be read, but *children of the
  engine-managed aura button render only while the aura exists* (proven by
  paradoxical's fullscreen-glow children). So the red "no bloom" text sits on our
  own frame (shown whenever our own non-secret combat+instance gate is active) and
  an opaque engine-shown region is layered on top. Bloom up → covered; bloom drops
  → engine hides the cover → text revealed. Pixel-exact, dispels/deaths included,
  zero prediction.
- **Gate** — everything Lifebloom activates only when: Resto spec (105) **and**
  `IsInInstance()` is `party`/`raid` **and** in combat. The gate toggles our own
  frames' visibility (never secret); containers/sounds are (re)built out of combat.
- **CastTimer** — pandemic-entry has no engine trigger, so a tiny audio-only timer
  tracks the player's own Lifebloom casts (`UNIT_SPELLCAST_SUCCEEDED`, never secret)
  and schedules the sound at `expiry − 4.5s`. Drives audio only; visuals stay 100%
  engine-driven.
- **No dynamic fallbacks.** Every engine mechanism is verified up front by the
  `Dev.lua` harness under forced secrets before feature code relies on it. If
  something fails we redesign that piece — no runtime degraded modes.

## Verification harness (`Dev.lua`, `/okb dev …`)

Kept in the repo, inert without `/okb dev on`. Run in-game with the 12.0
secret-simulation CVars forced on to burn down every engine uncertainty before
building feature modules. See `Dev.lua` for the exact checklist and record each
result below.

Secret-simulation CVars (session-only, don't persist across restart):
`secretAurasForced 1`, `secretSpellcastsForced 1`, `secretUnitIdentityForced 1`.
Query fns: `C_Secrets.HasSecretRestrictions / ShouldAurasBeSecret / …`.
Addon-dev test encounter: MOTHERLODE!! (beach right of the entrance).

### Harness results

| Check | Result | Notes |
|---|---|---|
| `Enum.UnitAuraSoundTrigger` members | **CONFIRMED** | Added, ApplicationsIncreased, Removed — no pandemic trigger. |
| Occlusion cover | **REJECTED (UX)** | user will not accept a covering object on screen. |
| Script handlers on a secret-driven aura frame | **CONFIRMED FORBIDDEN** | `Button:SetShown()` / `Frame:AddSecretAspect(): Cannot be called with secrets due to existing script handlers`. Attaching OnShow/OnHide/HookScript to the AuraContainer button or an AddPandemicRegion frame makes the engine refuse to drive it. **No Lua callback exists for a secret aura's presence/absence.** |
| CDM Lifebloom discovery | **CONFIRMED** | Lifebloom is a BuffBar item (`cooldownID=9020` in the captured scans). The 12.1.7 scan identifies it with tracking aura `1227806`; recognize that and cast spell `33763` rather than hardcoding the cooldown ID. Find it through `BuffBarCooldownViewer.itemFramePool`; `GetItemContainerFrame` returns the viewer/container, not the item. |
| CDM gain/drop signal | **CONFIRMED** | Native `OnAuraInstanceInfoSet/Cleared` hooks emitted APPLIED and DROPPED with `IsActive()` changing true/false. |
| CDM pandemic signal | **CONFIRMED** | Native `ShowPandemicStateFrame/HidePandemicStateFrame` hooks emitted PANDEMIC-IN and PANDEMIC-OUT. Track the method signal directly because ArcUI may hide the actual `PandemicIcon`. |
| Refresh / target swap semantics | **CONFIRMED** | Refreshing in pandemic emits PANDEMIC-OUT. Refreshes and target swaps never emit DROPPED; DROPPED fires only when Lifebloom runs out completely. |

### Hard constraint and sanctioned exception

General secret-aura state still cannot be observed by Lua: AuraContainer buttons reject
script handlers, and `AddAuraSound` plays inside the engine without a Lua callback. The
Blizzard CDM item is the sanctioned exception used here. Its native lifecycle methods
and `IsActive()` expose exact Lifebloom transitions without reading aura data or predicting
from casts. The verified BuffBar item reports the player's Lifebloom regardless of which
ally holds it.

**Source:** `../../../Games/.../AddOns/ArcUI/CDM_Module/Arc_Auras/ArcUI_ArcAurasAuraSounds.lua`
and `.../CDM_Enhance/ArcUI_CDMAuraAlerts.lua` — shipping 12.1 addon, same engine APIs.

## Files

| File | Purpose |
|---|---|
| `Constants.lua` | Spell IDs, spec tables, pandemic threshold, DB defaults (per-event alert config) |
| `Core.lua` | DB init, spec/combat/instance gates, shared event dispatch, `/okb` router, AuraContainer loader |
| `CDMTracker.lua` | Finds the CDM Lifebloom frame, hooks the 4 native methods, exposes applied/dropped/pandemicEnter/pandemicLeave callbacks + IsBloomUp/IsPandemic |
| `Alert.lua` | Center "no bloom"/"bloom" text + per-event sound/TTS, driven by CDMTracker under the gate; `/okb test` |
| `Migration.lua` | One-time import of the old `SimpleDurabilityLifebloomDB` macro settings and boss favorites |
| `MacroManager.lua` | Maintains the Lifebloom macro, detects the active raid boss, and selects dungeon tanks or ordered boss favorites |
| `Settings.lua` | Blizzard Settings panel with a live SharedMedia font picker, per-message text/size/color, sound/TTS selection, previews, and dropped-audio repeat delay |
| `BossFavorites.lua` | Separate Blizzard Settings subpage for the macro and per-boss favorites; `/okb macro` |
| `Dev.lua` | CDM hook logger (`/okb dev on` → prints each transition) |
| `.github/workflows/release.yml` | Packages a versioned WoWUp release on every `main` push |

Raid macro behavior: the active boss's connected favorites are used in configured
order, followed by self. With no active boss, an empty list, or no configured
favorite in the group, the macro self-casts. Dungeons still target the tank and
fall back to self.

## SavedVariables

Single `OkBloomerDB = { version, alert = {…}, tracker = {…}, macro = {…}, migrated = {…} }`.
`Migration.lua` deep-copies the macro name, enabled state, and boss favorites
from `SimpleDurabilityLifebloomDB` once and never writes back to it.
