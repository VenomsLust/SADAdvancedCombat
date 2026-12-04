# Skirmish

An Advanced Combat feature that adds a **Skirmish** toggle to every
survivor's *Other restrictions* (character panel, below *Fight back attackers*).

A **drafted** survivor with Skirmish on keeps enemies near the edge of their
weapon range:

- When an enemy that is **after this survivor** comes closer than 55% of their
  weapon range, they step back, away from every active enemy in range, to about
  95% of it, then go back to shooting their own target.
- The step ends as soon as that pursuer dies, turns on someone else or falls back.
- Idle, grazing, sleeping or fleeing enemies don't trigger a step.
- **Slowed** survivors (under 90% movement, e.g. a lightning injury) hold their
  ground: they can't outrun the bugs anyway.
- Two steps within 8 seconds **pin** a survivor for 8 seconds (stand and shoot), so
  a pursuer as fast as them can't keep them walking.
- Melee survivors are left alone; undrafted survivors are left to the game's AI;
  targets are never changed for you.

Tested against 12-skarabei packs (incl. explosive ones): with the toggle on, the
four fighters finished at 96-100% health, versus two hurt without it.

The toggle's id is `sad_skirmish`, the one the SAD Bridge and the old Skirmish Mode mod used,
so the setting carries over in existing saves. Don't enable the old Skirmish Mode mod
alongside Advanced Combat: both would move the same survivors.

Tuning lives in `AdvancedCombat.Skirmish.Config` (`mod/AdvancedCombat/Code/Skirmish.lua`):
`give`, `keep`, `min_range_m`, `slow_movement`, `cooldown_ms`, `pin_steps`, `pin_window_ms`.
