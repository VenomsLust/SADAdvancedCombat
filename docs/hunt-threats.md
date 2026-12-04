# Hunt Threats

An Advanced Combat feature that adds a **Hunt Threats** toggle to every survivor's
*Other restrictions*.

A **drafted** survivor with Hunt Threats on doesn't stand idle while threats are near.
When they have no living target and stand idle, they attack the **closest threat within
50 m**, preferring threats that are coming at someone over idle or grazing ones.

- Only idle drafted survivors get an order. Between shots the game reports no target, and
  re-ordering then would interrupt the fight.
- At most one order per survivor every 2 s of game time.
- A survivor that Skirmish has running is left alone; when the run ends with no enemy in
  range, Hunt Threats sends them after the next one.
- Undrafted survivors are left to the game's AI.

Toggle id: `ac_hunt_threats`. Tuning in `AdvancedCombat.HuntThreats.Config`: `radius_m`,
`retry_ms`. The SAD Bridge's `advanced_combat action=set` changes them live.
