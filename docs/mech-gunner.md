# Mech Gunner

An Advanced Combat feature without a toggle (`Code/MechGunner.lua`, tests in
`tests/test_mech_gunner.py`). Confirmed working in game.

A drafted mech given a **move order** fires its **machine gun on the way**, like a tank.
In the game it only shoots standing still.

- **Combat mech:** the torso and arms turn to the target, in any direction, while the legs
  keep to the path. With no target the torso faces the path again.
- **Light mech:** its gun turns up to 60 degrees to either side of its body, and its body
  faces the way it walks. It picks the closest enemy its gun can reach, and can't fire at
  what's behind it.
- **Targets** are the game's own choice, as for a drafted mech standing idle. It keeps one for
  2 s, then looks for a better one. It leaves [spared](spare.md) creatures alone.
- **Range, rate of fire, hit chance and damage** are the game's; there's no penalty for
  moving.
- **Unchanged:** Leap, Barrage, attack orders and attack-move (which still stops to shoot).

How: the game's attack command stops a unit before it shoots, but aiming a mech only turns
the parts on top, and the shot is animated on the gun. So while the move command walks, the
mod aims and fires with the game's own functions. The mech never has an `attack_target` on
the way: that would change its path and put it in combat. The aiming loop isn't saved with
the game. A shot is, so it runs the game's code only.

Settings (`AdvancedCombat.MechGunner.Config`): `enabled` (on/off), `aim_ms`, `aim_deg`,
`retarget_ms`, `search_ms`.
