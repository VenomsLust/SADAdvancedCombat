# Skirmish

An Advanced Combat feature that adds a **Skirmish** toggle to every
survivor's *Other restrictions* (character panel, below *Fight back attackers*).

Skirmish applies whenever a survivor with it on and a ranged weapon is **in combat**:
drafted, or undrafted and fighting (for example with *Fight back attackers*). Undrafted
survivors who are working or fleeing are left to the game.

They **stay near their maximum range**: they back off while reloading, and stop to shoot
once reloaded.

1. Standing, they shoot as usual.
2. While their weapon cools down between shots and an enemy that is **after them** is
   closer than 93% of their weapon range, they run: away from every active enemy in
   range, towards a point 93-98% of it from the nearest one (picked anew for each run).
3. Just before the weapon is ready, if no pursuer is **at their heels** (within 4 m),
   they stop, turn and fire at the **closest enemy in range**. With a pursuer at their
   heels they keep running, but for at most 1.5 s past ready; then they fire anyway, so
   a pursuer as fast as them can't keep them from ever shooting.
4. They also stop running once no pursuer is closer than the distance the run was for.

**Fast weapons.** A weapon that reloads in under 1.8 s (with the survivor's Combat skill
and traits, e.g. a skilled survivor's laser pistol, or most weapons with Sniper Eye) leaves
no time to turn and run between two shots. These survivors fall back for 1.5 s instead,
skipping the shots they could have fired, then stand and shoot for at least 2 s before
falling back again. With a pursuer within 60% of their range they fall back after one shot.

**Shooters.** All of this is for enemies the survivor **outranges**. Inside a shooter's own
range (e.g. a Shrieker's 14 m, plus 1 m) a fast weapon also gets only one shot before they
fall back again. They don't back away from an enemy that **matches or outranges** them
(e.g. a robot with a railgun): that would only give up their own shots.

**Cover.** From shooters after them that match or outrange them, or that **fly**, they seek
cover instead. The game lowers a shot's hit chance by how much of the target the shooter
can't see, and trees and leafy bushes hide them. Between shots they look at the trees and
bushes within 30 m (the nearest 40) for a spot that hides at least 30 percentage points more
of them than where they stand, with the enemy they're shooting at still in range and in
sight. Behind a trunk, or in the middle of a dense bush, they couldn't shoot back, so they
stand at its edge, which hides about a third of them. Idle and with nothing in range, they
hide as well as they can, e.g. inside a bush. They look again at most every 3 s.

- On a long way there they turn and fire whenever the weapon is ready and the shot is clear,
  then go on to the same spot (if it's still good). Within 3 m of it they get there first. A
  fast weapon skips shots, as when falling back: one about every 1.5 s.
- With no such spot, they stand and shoot. They don't stop closing in on a far target.
- Some weapons ignore cover (crawler lasers and missiles, a vulture's stones): from those
  they don't seek any.
- "Fly" means travelling through the air. One that hovers to shoot, like a Hummingfly, is slow
  then: if they outrange it, they kite it like any other bug.
- A bug they outrange coming close goes first: they kite it, leaving cover if need be.

**Busy elsewhere.** If a pursuer gets within 60% of their range while they're after another
target (for example chasing one that flees, with *Hunt Threats* on), they turn on the pursuer.

**Walls.** If the way straight back is walled off or needs a long detour (over 1.5 times the
distance), they take the straightest way out up to 90 degrees off that isn't. If there is
none, they stand and shoot, and look again after a second.

**Bugs too close.** While reloading, if **any** active enemy is within 5 m (whoever it's
after: a pack charging through the group past them), they take a short step of about 4 m
away from it, by the same path rules. On arrival, or once the weapon is ready, they turn
and fire at the closest enemy. If that enemy turns on them mid-step, the step becomes a
normal run.

**Running towards allies.** When they run, they prefer to end up inside an **ally's firing
range** (another survivor in combat with a ranged weapon, within 90% of that ally's range).
They take the straightest way out that gets them there, turning up to 90 degrees off
straight away from the enemies, and never a way that passes within 5 m of an enemy. If
no such way exists (for example the allies are on the enemies' side: they're cut off),
they run straight away as before.

**Towers.** With a **vacant tower** within 20 m, their runs and steps back head for the
tower instead of straight away from the enemies. A run goes all the way to the top (the
same spot the game's *Climb* order walks to), and a step back goes 4 m towards it, or up
it if it's that close. The usual rules still end a run toward a tower early (weapon
ready and no pursuer at their heels, or no pursuer close any more), except in the last
3 m, where they finish the climb. On top they turn and fire at the closest enemy in
range. With nothing to run from they don't move, so drafting someone next to a tower
doesn't send them up it.

Vacant means built and usable, nobody on it, and no other Skirmish survivor already
heading up. A tower whose way there passes within 5 m of an enemy is skipped, and so is
one they couldn't get up, for 10 s.

Once **on a tower they stay** until you order them off or undraft them: no runs, no
steps back, and the game's own combat doesn't move them either. Normally it steps a
fighter away from an enemy that is too close, walks them around for a line of fire, or
switches to the knife and closes in, any of which takes them down. On a tower they only
shoot, from where they stand, and Hunt Threats only sends them after threats within
their weapon range. Undrafted survivors go back to work when the fight is over, as the
game has them do.

Details:

- Weapons have no magazines: "reloading" is the weapon's cooldown between shots
  (1.5-6 s of game time, shorter with Combat skill). The ranged weapon's own timer is
  used, not the melee backup's.
- Skirmish checks every 0.25 s of game time at every game speed.
- A bug charging in counts as after them from the start, not only once it has noticed them.
- Idle, grazing, sleeping or fleeing enemies don't trigger a run.
- **Slowed** survivors hold their ground: under **50% of their normal speed**, where normal
  is their base speed with their traits (e.g. Hardworking +25%). Temporary effects such as
  injuries count as slowing them; the night-time "It's dark" -20% alone doesn't.
- Melee survivors are left alone; an order you give mid-run takes over.

The toggle's id is `sad_skirmish`, the one the SAD Bridge and the old Skirmish Mode mod used,
so the setting carries over in existing saves. Don't enable the old Skirmish Mode mod
alongside Advanced Combat: both would move the same survivors.

Tuning lives in `AdvancedCombat.Skirmish.Config` (`mod/AdvancedCombat/Code/Skirmish.lua`):
`keep_min`, `keep_max`, `min_range_m`, `slow_pct`, `min_run_ms`, `fast_ms`, `fall_back_ms`,
`stand_ms`, `near_pct`, `defend_ms`, `detour_pct`, `blocked_retry_ms`, `lead_ms`, `heels_m`,
`heels_grace_ms`, `min_step`, `ally_cover` (on/off), `cover_pct`, `path_clear_m`, `crowd_m`, `back_step_m`,
`reach_margin_m`, `seek_cover` (on/off), `cover_m`, `cover_gain_pct`, `cover_every_ms`,
`towers` (on/off), `tower_m`, `tower_finish_m`, `tower_retry_ms`. The SAD Bridge's `advanced_combat action=set` changes them live.
