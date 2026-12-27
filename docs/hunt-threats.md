# Hunt Threats

An Advanced Combat feature that adds a **Hunt Threats** toggle to every survivor's
*Other restrictions*.

A **drafted** survivor with Hunt Threats on doesn't stand idle while threats are near.
When they have no living target and stand idle, they attack the **closest threat within
their hunt radius**, preferring threats that are coming at someone over idle or grazing
ones. The hunt radius is **twice their weapon range** (short bow 25 m: 50 m; laser
blaster 20 m: 40 m; railgun 50 m: 100 m), and at least 20 m for melee fighters.

- Only idle drafted survivors get an order. Between shots the game reports no target, and
  re-ordering then would interrupt the fight.
- At most one order per survivor every 2 s of game time.
- They **pursue a target that flees**, but keep an eye out: as soon as another threat that
  isn't fleeing is within their weapon range, they switch to it, ones coming at someone
  first. A target you order them to attack is kept.
- A survivor that Skirmish has running is left alone; when the run ends with no enemy in
  range, Hunt Threats sends them after the next one.
- On a tower, the hunt radius is their weapon range, so they don't climb down to chase.
- Undrafted survivors are left to the game's AI.

Toggle id: `ac_hunt_threats`. Tuning in `AdvancedCombat.HuntThreats.Config`: `range_factor`
(1-5, default 2), `min_radius_m`, `retry_ms`. The SAD Bridge's `advanced_combat action=set` changes them live.
