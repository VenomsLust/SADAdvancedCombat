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

**Bugs too close.** While reloading, if **any** active enemy is within 5 m (whoever it's
after: a pack charging through the group past them), they take a short step of about 4 m
away from it, by the same path rules. On arrival, or once the weapon is ready, they turn
and fire at the closest enemy. If that enemy turns on them mid-step, the step becomes a
normal run.

**Running towards cover.** When they run, they prefer to end up inside an **ally's firing
range** (another drafted survivor with a ranged weapon, within 90% of that ally's range).
They take the straightest way out that gets them there, turning up to 90 degrees off
straight away from the enemies, and never a way that passes within 5 m of an enemy. If
no such way exists (for example the allies are on the enemies' side: they're cut off),
they run straight away as before.

Details:

- Weapons have no magazines: "reloading" is the weapon's cooldown between shots
  (1.5-6 s of game time, shorter with Combat skill). The ranged weapon's own timer is
  used, not the melee backup's.
- Idle, grazing, sleeping or fleeing enemies don't trigger a run.
- **Slowed** survivors hold their ground: under **50% of their normal speed**, where normal
  is their base speed with their traits (e.g. Hardworking +25%). Temporary effects such as
  injuries count as slowing them; the night-time "It's dark" -20% alone doesn't.
- Melee survivors are left alone; undrafted survivors are left to the game's AI; an
  order you give mid-run takes over.

The toggle's id is `sad_skirmish`, the one the SAD Bridge and the old Skirmish Mode mod used,
so the setting carries over in existing saves. Don't enable the old Skirmish Mode mod
alongside Advanced Combat: both would move the same survivors.

Tuning lives in `AdvancedCombat.Skirmish.Config` (`mod/AdvancedCombat/Code/Skirmish.lua`):
`give`, `keep`, `min_range_m`, `slow_pct`, `min_run_ms`, `lead_ms`, `heels_m`,
`heels_grace_ms`, `min_step`, `ally_cover` (on/off), `cover_pct`, `path_clear_m`, `crowd_m`, `back_step_m`. The SAD Bridge's `advanced_combat action=set` changes them live.
