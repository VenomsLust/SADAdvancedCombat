# SAD Advanced Combat

**Advanced Combat**, a *Stranded: Alien Dawn* mod of combat enhancements.

## Features

| Feature | What it does |
|---|---|
| [Skirmish](docs/skirmish.md) | A per-survivor *Skirmish* toggle: ranged fighters in combat (drafted or not) stay near their maximum range: they back off while reloading, then stop and fire at the closest enemy; from long-range or flying shooters they seek cover at trees and bushes; with a vacant tower nearby they run up it and hold it. |
| [Hunt Threats](docs/hunt-threats.md) | A per-survivor *Hunt Threats* toggle: drafted survivors left idle with no target attack the closest threat within twice their weapon range, and switch from a fleeing one to another that comes within range. |
| [Ranged Weapons Only](docs/ranged-only.md) | A per-survivor *Ranged Weapons Only* toggle: survivors with a ranged weapon never switch to melee. |
| [Help fight back attackers](docs/help-fight-back.md) | Extends the game's *Fight back attackers* (no toggle of its own): undrafted survivors join a fight near them before the enemy bites, and keep fighting while threats are in range. |
| [Spare](docs/spare.md) | No toggle: survivors, mechs and battle drones stop attacking a creature once it is pacified, tamed or marked for taming. Ordering them to attack it still works. |
| [Escort](docs/escort.md) | Battle drones (Robots DLC): select an undrafted drone and right-click a survivor to have it follow and protect them. |
| [Mech Gunner](docs/mech-gunner.md) | No toggle: a drafted mech given a move order fires its machine gun on the way, like a tank. |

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

The Workshop preview is `mod/AdvancedCombat/Images/Preview.jpg` (1024×1024, under Steam's
1 MB limit). Its full-size source is `art/preview-source.png`, which is not shipped.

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

## License

MIT. See [LICENSE](LICENSE).
