# Escort

Status: built (`Code/Escort.lua`, tests in `tests/test_escort.py`). v1.0 was tried in
game: the order works, but a drone whose survivor was indoors flew back and forth. v1.1
waits outside instead: one drone was seen hovering in place near its sleeping survivor.
v1.2 (panel status) works. v1.3 (new targeting,
60 / 80 m) held up in a big fight; the switch to an attacker and the turn back at 80 m were
too hard to follow there to confirm.

An Advanced Combat feature for **battle drones** (Robots DLC). Select an **undrafted**
battle drone and right-click a survivor: the menu offers **Escort &lt;name&gt;**, or
**Stop escorting &lt;name&gt;** when it already escorts them.

An escorting drone:

- **follows** the survivor (or the mech they pilot) within 6 m;
- **waits outside** while they are indoors: hovers where it is if within 15 m of them,
  else goes to the closest spot outside;
- **attacks** the hostile closest to the survivor, within 60 m of them. One that is
  attacking them comes first. Grazing, sleeping or fleeing creatures are left alone;
- **spares** creatures that are pacified, tamed or marked for taming, and breaks off if its
  target becomes one. One marked for taming that attacks someone again is fair game;
- **switches target** mid-fight by the same rule, but only to one at least 5 m closer to
  the survivor, so it doesn't keep switching in a swarm;
- **says so**: its info panel shows *Escorting &lt;name&gt;* as the Activity, where the
  game would show *Idle*;
- **comes back**: after the fight, or when it ends up more than 80 m from the survivor.
  It then starts no new attack for 3 s.

**Drafted drones behave as the game has them.** The right-click menu only opens for
undrafted units, so a drafted drone's right-click stays move / attack. Drafting a drone
ends its escort.

| | |
|---|---|
| *Stop escorting*, drone drafted or garrisoned, survivor dead | the escort ends |
| drone awaiting repair, its station off | waits, then resumes |
| survivor on an expedition | waits until they're back |
| survivor drafted or asleep | keeps going |

One drone escorts one survivor; several drones can escort the same one, each ordered by
itself (the menu takes one selected unit). The assignment is saved with the game.

## How it works

- **Menu:** two `DirectOrder` presets, added on `Msg("GenerateDirectOrders")`.
- **Following:** the game's `CmdFollowLeader`, with the drone's `leader` set directly.
  `SetLeader` would also add it to the survivor's `followers`, which the game drops when
  the survivor is drafted, and calls `TryForceSleep` on when they fall asleep; drones
  don't have that method.
- **Leaving the station:** `CmdGotoPos` first, since `CmdFollowLeader` doesn't exit a
  holder.
- **Never idle:** an idle drone flies home, and at 5x speed over a second of game time
  passes between ticks, enough to dock again. So hovering (the game's `CmdDraftMode` at
  importance 0; the drone isn't drafted) is queued behind every `CmdGotoPos` and attack.
- **Attacking:** the game's `ShouldRespondToAttack` / `RespondToAttack`, as a distress
  call does. Switching skips `ShouldRespondToAttack`, which refuses while the current
  target fights back.

The survivor is stored on the drone as `ac_escort`.

`AdvancedCombat.Escort.Config`: `follow_m`, `wait_m`, `spot_m`, `guard_m`, `switch_m`, `leash_m`,
`retry_ms`, `recall_ms`. `stats()`: `{ escorting = n, attacks = n }`.

## To check in game

1. **Menu:** the entries show with the right name, and only for an undrafted drone.
2. **From the station:** the drone leaves its pad and catches up; it flies smoothly behind
   a walking survivor and doesn't keep landing or jittering when they stand still.
3. **Indoors:** it waits outside, still, at 1x and 5x speed, also with its station next to
   the building, and follows again when they come out.
4. **Fight:** it goes for the hostile closest to the survivor, leaves a big one when
   something else attacks them, turns back at 80 m, and returns after the fight.
5. **Draft the survivor** mid-escort: it stays with them. **Draft the drone:** it stops.
6. **Save and load** with an escort running.
