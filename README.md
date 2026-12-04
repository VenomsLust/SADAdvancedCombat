# SAD Advanced Combat

**Advanced Combat**, a *Stranded: Alien Dawn* mod of combat enhancements.

## Features

| Feature | What it does |
|---|---|
| [Skirmish](docs/skirmish.md) | A per-survivor *Skirmish* toggle: drafted ranged fighters step back to keep enemies near the edge of their weapon range. |

## Installing

Copy `mod/AdvancedCombat` to `%APPDATA%\Stranded - Alien Dawn\Mods\AdvancedCombat`,
then enable *Advanced Combat* in the game's Mod Manager.

## Layout

- `mod/AdvancedCombat/Code/AdvancedCombat.lua`: the core, loaded first. It owns the
  `AdvancedCombat` table, sandbox-safe helpers (`AdvancedCombat.Util`) and one
  real-time loop that installs and ticks every registered feature.
- `mod/AdvancedCombat/Code/<Feature>.lua`: one file per feature. It builds a table with
  `install()`, `active()` and `tick()` and calls `AdvancedCombat.register("<Feature>", t)`.

Other mods use the public API (`AdvancedCombat.API == 1`): `describe()`, `set(feature, key,
value)`, `toggle(feature, unit, on)` and `is_on(feature, unit)`. Each mod has its own Lua
environment, so they find the table through `ModsLoaded` (the entry with `id ==
"AdvancedCombat"`, then `env.AdvancedCombat`). The SAD Bridge uses it for its
`advanced_combat` command and `combat engage skirmish=true`.

To add a feature: write `Code/<Feature>.lua`, list it in `metadata.lua` (`code`) and
`items.lua`, add `docs/<feature>.md` and a row above, and add tests in `tests/`.

## Tests

The tests run the mod's Lua (every code file, in `metadata.lua` order) in an embedded
Lua 5.4 inside a copy of the game's mod
sandbox, with stubbed engine functions.

```powershell
python -m venv .venv
.venv\Scripts\pip install -e .[dev]
.venv\Scripts\python -m pytest
```
