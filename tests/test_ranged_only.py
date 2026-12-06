"""Ranged Weapons Only: survivors with a ranged weapon don't switch to melee."""

SCENE = r"""
g_Classes.Human.UnitRestrictions = {}
Resources = { Ranged_ShortBow = { AttackType = "ranged" }, Melee_HuntingKnife = { AttackType = "melee" } }
function g_Classes.Human:GetAttackWeapons()
  if self.no_bow then return "Melee_HuntingKnife" end
  return "Ranged_ShortBow", "Melee_HuntingKnife"
end
Archer = setmetatable({ handle = 1 }, { __index = g_Classes.Human })
"""


def weapons(rt):
    return list(rt.eval("{ Archer:GetAttackWeapons() }").values())


def test_only_the_ranged_weapon_with_the_toggle_on(mod):
    rt, AC = mod(SCENE)
    assert AC.RangedOnly.install()
    assert weapons(rt) == ["Ranged_ShortBow", "Melee_HuntingKnife"]  # toggle off: the game's answer
    rt.execute("Archer.ac_ranged_only = true")
    assert weapons(rt) == ["Ranged_ShortBow"]
    rt.execute("Archer.no_bow = true")
    assert weapons(rt) == ["Melee_HuntingKnife"]  # no ranged weapon: melee as usual
    ids = [r.id for r in rt.globals().g_Classes.Human.UnitRestrictions.values()]
    assert "ac_ranged_only" in ids


def test_wraps_the_game_method_only_once(mod):
    rt, AC = mod(SCENE)
    human = rt.globals().g_Classes.Human
    first = human.GetAttackWeapons  # wrapped at load (register installs)
    assert AC.RangedOnly.patch() and AC.RangedOnly.patch()
    assert rt.eval("rawequal")(human.GetAttackWeapons, first)
    rt.execute("Archer.ac_ranged_only = true")
    assert weapons(rt) == ["Ranged_ShortBow"]  # not filtered twice into nothing


# Another mod wrapping the same method on top of ours. Its patch re-wraps
# whenever its wrapper isn't the class's method any more (a common pattern).
OTHER_MOD = r"""
OtherCalls = 0
function OtherPatch()
  local cur = g_Classes.Human.GetAttackWeapons
  if cur == OtherWrapper then return end
  OtherWrapper = function(self, ...)
    OtherCalls = OtherCalls + 1
    return cur(self, ...)
  end
  g_Classes.Human.GetAttackWeapons = OtherWrapper
end
"""


def test_leaves_another_mods_wrapper_on_top(mod):
    rt, AC = mod(SCENE + OTHER_MOD)
    human = rt.globals().g_Classes.Human
    rt.execute("OtherPatch()")
    theirs = human.GetAttackWeapons
    assert AC.RangedOnly.patch()
    assert rt.eval("rawequal")(human.GetAttackWeapons, theirs)  # not wrapped again
    rt.execute("Archer.ac_ranged_only = true")
    assert weapons(rt) == ["Ranged_ShortBow"]  # ours still runs underneath theirs


def test_no_wrapper_chain_with_a_rewrapping_mod(mod):
    rt, AC = mod(SCENE + OTHER_MOD)
    for _ in range(50):  # both install loops running for a few minutes
        rt.execute("OtherPatch()")
        AC.RangedOnly.patch()
    rt.execute("OtherCalls = 0")
    weapons(rt)
    assert rt.globals().OtherCalls == 1  # one layer each, not a growing chain
