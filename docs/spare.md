# Spare

An Advanced Combat feature without a toggle (`Code/Spare.lua`, tests in
`tests/test_spare.py`). Tried in game: an escorting drone kept shooting, because its Combat
job picked the pacified bug again each time it broke off. Fixed in v1.1, and confirmed
in game: nobody attacked pacified creatures.

Survivors, the mechs they pilot and battle drones **stop attacking a creature once it is pacified, tamed or marked for taming**,
drafted or not. The game only does this for pacifying weapons; anyone else keeps going
until it's dead.

- **You can still have it killed:** an attack order given once it's pacified goes through.
- **Marked for taming but attacking someone:** not spared.
- **Pacification wears off:** then it's a normal target again (the game also cancels the
  taming).
- The other features (Skirmish, Hunt Threats, Fight back attackers) don't pick spared
  creatures, and [escorting drones](escort.md) break off too.
- **Turrets** don't pick it either, but one already shooting at it goes on.
- **Mechs** (v1.2, not tried in game yet): the machine gun stops, standing or walking. A
  Barrage you ordered still lands.
- Not covered: hunting.

How: the game's own target search asks `IsAttackTarget`, which is wrapped to say no (for
survivors, mechs, turrets and battle drones). A unit already attacking it is told to ignore it for
`ignore_ms` (the game's `SetAttackTargetIgnored`), which ends the attack the normal way. A
new order clears it.
