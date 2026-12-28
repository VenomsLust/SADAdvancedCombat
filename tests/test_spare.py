"""Spare: survivors stop attacking a creature once it's pacified or to be tamed."""

import pytest

SCENE = r"""
Clock = 10000
function GameTime() return Clock end
g_Classes.Skarabei = {}
g_Classes.Human.IsAttackTarget = function(self, t, x) return x or "yes" end
B = make("Skarabei", 60, { command = "CmdGotoPos" })
Ada = HandleToObject[1]
Ignored = {}
Ada.SetAttackTargetIgnored = function(self, t, ms) Ignored[t] = Clock + ms; Last = ms end
Ada.IsAttackTargetIgnored = function(self, t) return (Ignored[t] or 0) > Clock end
-- An attack starts: the game clears the ignore (SetAttackTarget).
function Attack(order, cmd)
  Ignored[B] = nil
  Ada.command, Ada.attack_target, Ada.attack_keep_target = cmd or "WaitAttackTarget", B, order
end
"""


@pytest.fixture
def sp(mod):
    rt, AC = mod(SCENE)
    return rt, AC.Spare


@pytest.mark.parametrize("order", ["true", "nil"])
@pytest.mark.parametrize("cmd", ["WaitAttackTarget", "CmdAttackMove"])
@pytest.mark.parametrize("spare", [
    "B.forced_pacification = true", "B.is_tamed = true",
    "B.GetTamingActivityObject = function() return {} end"])
def test_stops_when_the_target_is_pacified(sp, order, cmd, spare):
    rt, SP = sp
    rt.execute(f"Attack({order}, '{cmd}')")
    assert SP.tick() == 0
    rt.execute(spare)
    assert SP.tick() == 1 and rt.eval("Ada:IsAttackTargetIgnored(B)")
    assert SP.tick() == 0  # told once


def test_an_order_on_a_pacified_creature_goes_through(sp):
    rt, SP = sp
    rt.execute("Attack(true)")
    SP.tick()
    rt.execute("B.forced_pacification = true")
    assert SP.tick() == 1
    rt.execute("Attack(true)")  # the player insists
    assert SP.tick() == 0 and not rt.eval("Ada:IsAttackTargetIgnored(B)")


def test_the_games_own_pick_of_a_pacified_creature_is_stopped(sp):
    rt, SP = sp
    rt.execute("B.forced_pacification = true; Attack(nil)")
    assert SP.tick() == 1


def test_the_games_search_skips_it(sp):
    rt, SP = sp
    SP.install()  # wrapped once
    search = "g_Classes.Human.IsAttackTarget(Ada, B)"
    assert rt.eval(search) == "yes"
    rt.execute("B.forced_pacification = true")
    assert rt.eval(search) is None


def test_hunting_is_left_alone(sp):
    rt, SP = sp
    rt.execute("Attack(nil, 'DoHunt')")
    SP.tick()
    rt.execute("B.forced_pacification = true")
    assert SP.tick() == 0


def test_hostile_again_after_it_wears_off(sp):
    rt, SP = sp
    rt.execute("B.forced_pacification = true; Attack(nil)")
    SP.tick()
    rt.execute("B.forced_pacification = false; Attack(nil)")
    assert SP.tick() == 0


MECH = r"""
M = make("CombatMech", 70, { command = "WaitAttackTarget", attack_target = B })
M.SetAttackTargetIgnored = Ada.SetAttackTargetIgnored
M.IsAttackTargetIgnored = Ada.IsAttackTargetIgnored
Ada.operated_mech = M
"""


@pytest.mark.parametrize("order", ["true", "nil"])
def test_a_piloted_mech_stops_too(sp, order):
    rt, SP = sp
    rt.execute(MECH + f"M.attack_keep_target = {order}")
    assert SP.tick() == 0
    rt.execute("B.forced_pacification = true")
    assert SP.tick() == 1 and rt.eval("M:IsAttackTargetIgnored(B)")


def test_a_mech_ordered_onto_a_pacified_creature_goes_on(sp):
    rt, SP = sp
    rt.execute("B.forced_pacification = true" + MECH + "M.attack_keep_target = true")
    assert SP.tick() == 0
