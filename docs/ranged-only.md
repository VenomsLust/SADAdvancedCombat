# Ranged Weapons Only

An Advanced Combat feature that adds a **Ranged Weapons Only** toggle to every survivor's
*Other restrictions*.

Survivors carry a ranged weapon and a melee one (for example a short bow and a hunting
knife). Before every attack the game picks the weapon whose range fits the distance
best, so a bug inside the bow's minimum range (1.5 m) gets the knife. With Ranged
Weapons Only on and a ranged weapon equipped, the survivor never switches to melee: the
game moves them back to firing range instead. Without a ranged weapon equipped they
fight with melee as usual.

It works by filtering `Human:GetAttackWeapons` for survivors with the toggle on; the game's
answer is unchanged for everyone else.

Toggle id: `ac_ranged_only`. No settings.
