# Help fight back attackers

Status: built (`Code/HelpFightBack.lua`, tests in `tests/test_help_fight_back.py`). v1.0
(trigger on hits only) was tried in game; v1.1 (approach trigger, keep fighting, no
toggle of its own) not yet.

An Advanced Combat feature that extends the game's own **Fight back attackers**. It has
no toggle of its own: every **undrafted** survivor with *Fight back attackers* on also:

- **helps**: joins the fight when an enemy goes for a survivor near them (or for them),
  before it bites, and when a survivor near them is hit;
- **keeps fighting**: once in a fight, takes on the next threat in range instead of
  going back to work, until no threat is left in range.

They fight exactly as with *Fight back attackers*, through the game's own response code.
*Fight back attackers*' rollover text says so.

## How the game does it

From the game's Lua (`ModTools\Src` in the game folder; plain source, nothing to unpack).

**Fight back attackers** (`allow_counter_strike`, `Lua/Human.lua:218`) changes one
thing: `HumanAutoResolve:IsAggressive` (`Lua/HumanExtension/HumanCombat.lua:152`).
Drafted survivors are always aggressive. Undrafted ones are aggressive only with the
toggle on and while not carrying out a direct order.

**When a survivor is hit** (`OnAttackReceived`, also `OnAttackAvoided` / `OnAttackNegated`):

1. `Human:TryRespondToAttack` (`HumanCombat.lua:46`) sends
   `Msg("HumanAttacked", human, attacker)`.
2. `UnitCombat:TryRespondToAttack` (`CommonLua/Libs/Camp/UnitComponents/UnitCombat.lua:570`):
   `ShouldRespondToAttack`, then `RespondToAttack(attacker)` (`UnitCombat.lua:685`):
   attack with `TryAttackTarget` if `IsAggressive("responding_to_attack")`, else
   `TryFlee`. Then **`EmitDistressCall`**: every survivor within **15 m (first hit) /
   20 m** runs the same `RespondToAttack(attacker, …, true)`.

**Why survivors went back to work mid-fight:** `WaitAttackTarget` only looks for a next
target through `FindAttackTarget`, which needs `IsAttackSearchActive`, and
`Human:IsAttackSearchActive` is false for undrafted survivors. So after each kill the
fight ends and the AI picks a job.

**Enemies show who they're after early:** `SetAttackTarget` sets `attack_target` at the
start of `WaitAttackTarget`, before the enemy closes in.

## Behaviour

**Help range**, measured from the helper:

- with **Hunt Threats on** for the helper: the Hunt Threats radius (`HT.radius(s)`:
  weapon range x 2, at least 20 m);
- with **Hunt Threats off**: their own weapon range (`GetAttackRange`);
- either way, **at least 20 m** (`Config.min_radius_m`).

**When they respond:**

1. **An enemy is coming at a survivor** (any enemy from the threat notifications whose
   `attack_target` is a survivor, the helper included) and that survivor is within the
   helper's range: they go after that enemy. Checked every tick (250 ms).
2. **A survivor within range is hit** (`OnMsg.HumanAttacked`): they go after the
   attacker at once.
3. **Keep fighting:** a helper who has been in a fight (sent by us, or seen fighting,
   including a plain *Fight back attackers* counter-attack) and is out of targets goes
   after the closest **active** threat within range: one that isn't idle, eating,
   sleeping or fleeing. When there's none left in range, the fight is over for them and
   the game sends them back to work.

Coming-at-a-survivor enemies win over keep-fighting ones; the closest wins within each.

**How:** the game's own checks and response, as a distress call does:
`ShouldRespondToAttack(enemy)`, then `RespondToAttack(enemy, 0, true)`.

**Skipped:** survivors without *Fight back attackers*, or that the game doesn't count as
aggressive (e.g. during a direct order), so `RespondToAttack` never sends anyone fleeing
from a distant fight; drafted survivors (Hunt Threats covers them); mech pilots;
fleeing survivors; anyone already fighting (in `WaitAttackTarget`, or with a target);
the survivor being hit. At most one order per helper every `retry_ms` of game time.

## Code

Feature `HelpFightBack`, file `Code/HelpFightBack.lua`, loaded after `HuntThreats.lua`.
`stats()`: `{ responses = n }`.

`install()` rewrites *Fight back attackers*' rollover text (the game's text is kept on
the entry as `ac_original_rollover_text`) and adds the `OnMsg.HumanAttacked` handler.
`OnMsg` can only append handlers and a mod reload runs in a fresh environment, so, as
with Ranged Weapons Only, a marker on the `Human` class (`AdvancedCombat_HelpFightBack`)
keeps it to one handler, which calls the latest loaded code. `tick()` runs the approach
and keep-fighting checks while some survivor has *Fight back attackers* on.

`AdvancedCombat.HelpFightBack.Config`:

| key            | default | limits    | meaning                                    |
|----------------|---------|-----------|--------------------------------------------|
| `min_radius_m` | 20      | 0-200     | help range is never shorter than this      |
| `retry_ms`     | 1000    | 250-30000 | at most one order per helper this often    |

## Rejected

- **A separate toggle:** v1.0 had *Help fight back attackers* next to *Fight back
  attackers*; folded into it in v1.1.
- **Working without Fight back attackers:** needs wrapping `IsAggressive` (resolved
  across several classes) or ordering with `COMBAT_FORCE_AGGRESSION`, which makes
  `Human:SetInCombat` treat it like "punching a pole": no combat state, job not ended.
- **Letting the game chain targets** (`COMBAT_LOOP`): needs `IsAttackSearchActive`,
  false for undrafted survivors.

## To check in game

1. **Approach:** a bug heading for a survivor 20 m from a *Fight back attackers*
   survivor: do they go for it before it bites?
2. **Keep fighting:** surrounded by bugs, they stay in the fight until the last one in
   range is dead, then go back to work. Grazing bugs nearby don't keep them from work.
3. **Reload:** after reloading the mod, one attack still gives one response.
