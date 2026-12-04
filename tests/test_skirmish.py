"""Skirmish: drafted ranged survivors with the toggle on keep their pursuers
near the edge of weapon range."""

import pytest

SCENE = r"""
g_Classes.Human.UnitRestrictions = { { id = "allow_counter_strike" } }
g_Classes.Skarabei = {}
Bug = make("Skarabei", 20, { Name = "Bug", command = "CmdForcedApproach", at = { 8000, 0 } })
Bug.IsDead = function(self) return self.dead end
Bug.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
g_NotificationObjs = { AnimalAttack = { Bug } }
Archer = HandleToObject[1]
Archer.at = { 0, 0 }
Archer.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
Archer.IsManuallyControlled = function(self) return self.drafted end
Archer.GetAttackRange = function(self) return 25000 end
Archer.IsSkillForbidden = function(self, k) return false end
Attacks = 0
Archer.TryAttackTargetReason = function(self, r, t)
  Attacks = Attacks + 1; self.attack_target = t; self.command = "WaitAttackTarget"; return true
end
Moves = {}
Archer.TrySetCommandImportance = function(self, imp, cmd, p)
  if cmd == "CmdGotoPos" then Moves[#Moves + 1] = { x = p[1], y = p[2] } end
  self.command = cmd; return true
end
Archer.attack_target = Bug
Clock = 1000
function RealTime() return Clock end
"""


@pytest.fixture
def sm(mod):
    rt, AC = mod(SCENE)
    return rt, AC.Skirmish


def test_installs_the_toggle_once(sm):
    rt, SM = sm
    g = rt.globals()
    assert SM.install_restriction() and SM.install_restriction()
    restr = g.g_Classes.Human.UnitRestrictions
    assert len(restr) == 2 and restr[2].id == "sad_skirmish" and restr[2].condition(g.Archer) is True
    assert g.g_Classes.Human.sad_skirmish is False


def test_kites_only_drafted_toggled_survivors_from_their_pursuer(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    assert SM.tick() == 0  # toggle off
    ex("Archer.sad_skirmish = true")
    assert SM.tick() == 0  # not drafted: the game's AI decides
    ex("Archer.drafted = true; Archer.command = 'WaitAttackTarget'; Bug.attack_target = HandleToObject[2]")
    assert SM.tick() == 0  # the bug is after someone else
    ex("Bug.command = 'Idle'; Bug.attack_target = Archer")
    assert SM.tick() == 0  # idle bugs are ignored
    ex("Bug.command = 'CmdForcedApproach'; Archer.Movement = 75000")
    assert SM.tick() == 0  # slowed: holds ground
    ex("Archer.Movement = 100000")
    assert SM.tick() == 1 and len(g.Moves) == 1
    assert g.Moves[1].x == -15750 and g.Moves[1].y == 0  # straight away, bug ends at 95% of 25 m
    ex("Clock = 1500")
    SM.tick()
    assert g.Archer.command == "CmdGotoPos"  # still chased: keeps going
    ex("Bug.dead = true; Clock = 2000")
    SM.tick()  # pursuer (and target) dead, last enemy gone: stops where she is
    assert g.Archer.command == "CmdDraftMode" and g.Attacks == 0


def test_returns_to_target_and_pins_against_a_fast_pursuer(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex("Archer.sad_skirmish = true; Archer.drafted = true; Archer.command = 'WaitAttackTarget'; Bug.attack_target = Archer")
    assert SM.tick() == 1
    ex("Archer.command = 'CmdDraftMode'")
    SM.tick()  # arrived: back on her own target
    assert g.Attacks == 1 and g.Archer.attack_target.handle == 20
    ex("Bug.at = { -12000, 0 }; Archer.at = { -15750, 0 }; Clock = 3000")
    assert SM.tick() == 1  # second step within 8 s: pinned now
    ex("Archer.command = 'WaitAttackTarget'; Bug.at = { -14000, 0 }; Clock = 5000")
    assert SM.tick() == 0  # pinned: stands and shoots
    ex("Clock = 12000")
    assert SM.tick() == 1  # pin over
    assert SM.state.pins == 1


def test_melee_fighters_are_left_alone(sm):
    rt, SM = sm
    rt.execute("Archer.sad_skirmish = true; Archer.drafted = true; Archer.command = 'WaitAttackTarget';"
               "Bug.attack_target = Archer; Archer.GetAttackRange = function() return 1500 end")
    assert SM.tick() == 0
