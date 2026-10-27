# OkBloomer

OkBloomer is a Restoration Druid Lifebloom alert for World of Warcraft Retail.
It uses Blizzard's Cooldown Manager state, so its alerts continue to work under
Midnight's secret-aura restrictions.

## Features

- Shows a configurable warning when Lifebloom expires completely.
- Shows a separate configurable warning during Lifebloom's pandemic window.
- Supports SharedMedia fonts and sounds, plus text-to-speech.
- Repeats the missing-Lifebloom audio until Lifebloom returns or combat ends.
- Creates and maintains a Lifebloom auto-target macro.
- Stores ordered favorite targets per raid boss; an empty boss list self-casts.
- Includes visual and audio previews in Blizzard's AddOns settings.

## Setup

Add Lifebloom to the Cooldown Manager's tracked buff bar. OkBloomer discovers
that native entry and follows it regardless of which ally currently has your
Lifebloom.

Live text and audio alerts activate during combat in dungeons and raids while
playing Restoration. The test commands below also work outside those conditions.

Open configuration through **Options > AddOns > OkBloomer** or `/okb options`.
Macro targeting and per-boss favorites have their own **Lifebloom Macro** page
under OkBloomer. Existing SimpleDurability Lifebloom settings are imported once.

## Commands

- `/okb options` opens configuration.
- `/okb status` reports the active spec, instance, and combat gate.
- `/okb cdm` reports whether the Lifebloom Cooldown Manager entry was found.
- `/okb macro` shows commands for the Lifebloom macro and boss favorites.
- `/okb test dropped`, `/okb test pandemic`, and `/okb test off` preview alerts.

## Development

Run `lua5.1 tests/cdm_tracker.lua` from the repository root. These offline tests
cover Lifebloom discovery using cast spell `33763` and CDM tracking aura `1227806`,
dev scan labels, and gated text/audio transitions. The release workflow runs them
before packaging and excludes the tests from the addon ZIP. In-game verification
is still needed for Blizzard's native hooks and secret-value behavior.
