# Skirmish

An Advanced Combat feature that adds a **Skirmish** toggle to every
survivor's *Other restrictions* (character panel, below *Fight back attackers*).

A **drafted** survivor with Skirmish on and a ranged weapon **runs while reloading**:

1. Standing, they shoot as usual.
2. While their weapon cools down between shots and an enemy that is **after them** is
   closer than 55% of their weapon range, they run: away from every active enemy in
   range, towards about 95% of it.
3. Just before the weapon is ready, if no pursuer is **at their heels** (within 4 m),
   they stop, turn and fire at the **closest enemy in range**. With a pursuer at their
   heels they keep running, but for at most 1.5 s past ready; then they fire anyway, so
   a pursuer as fast as them can't keep them from ever shooting.
4. They also stop running once no pursuer is in the danger band any more.

Details:

- Weapons have no magazines: "reloading" is the weapon's cooldown between shots
  (1.5-6 s of game time, shorter with Combat skill). The ranged weapon's own timer is
  used, not the melee backup's.
- Idle, grazing, sleeping or fleeing enemies don't trigger a run.
- **Slowed** survivors (under 90% movement, e.g. a lightning injury) hold their ground.
- Melee survivors are left alone; undrafted survivors are left to the game's AI; an
  order you give mid-run takes over.

The toggle's id is `sad_skirmish`, the one the SAD Bridge and the old Skirmish Mode mod used,
so the setting carries over in existing saves. Don't enable the old Skirmish Mode mod
alongside Advanced Combat: both would move the same survivors.

Tuning lives in `AdvancedCombat.Skirmish.Config` (`mod/AdvancedCombat/Code/Skirmish.lua`):
`give`, `keep`, `min_range_m`, `slow_movement`, `min_run_ms`, `lead_ms`, `heels_m`,
`heels_grace_ms`, `min_step`. The SAD Bridge's `advanced_combat action=set` changes them live.
