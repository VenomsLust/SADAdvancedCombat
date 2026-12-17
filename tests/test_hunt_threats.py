"""Hunt Threats: drafted, idle survivors with no target attack the closest threat."""

import pytest

SCENE = r"""
g_Classes.Human.UnitRestrictions = { { id = "allow_counter_strike" } }
g_Classes.Skarabei = {}
local function enemy(handle, x, cmd)
  local e = make("Skarabei", handle, { Name = "Bug", command = cmd, at = { x, 0 } })
  e.IsDead = function(self) return self.dead end
  e.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
  return e
end
Grazer = enemy(20, 10000, "Idle")
Runner = enemy(21, 30000, "CmdForcedApproach")
Distant = enemy(22, 90000, "CmdForcedApproach")
g_NotificationObjs = { AnimalAttack = { Grazer, Runner, Distant } }
Hunter = HandleToObject[1]
Hunter.GetPos = function(self) return point(0, 0, 0) end
Hunter.IsManuallyControlled = function(self) return self.drafted end
Hunter.range = 25000  -- a short bow: hunts within 50 m
Hunter.GetAttackRange = function(self) return self.range end
Orders = {}
Hunter.TryAttackTargetReason = function(self, r, t)
  Orders[#Orders + 1] = t.handle; self.attack_target = t; self.command = "WaitAttackTarget"; return true
end
Clock = 10000
function GameTime() return Clock end
"""


@pytest.fixture
def ht(mod):
    rt, AC = mod(SCENE)
    return rt, AC.HuntThreats


def orders(rt):
    return list(rt.globals().Orders.values())


def test_installs_its_toggle(ht):
    rt, HT = ht
    assert HT.install()
    ids = [r.id for r in rt.globals().g_Classes.Human.UnitRestrictions.values()]
    assert "ac_hunt_threats" in ids


def test_hunts_the_closest_active_threat_when_idle(ht):
    rt, HT = ht
    ex = rt.execute
    ex("Hunter.command = 'CmdDraftMode'")
    assert HT.tick() == 0  # toggle off
    ex("Hunter.ac_hunt_threats = true")
    assert HT.tick() == 0  # not drafted
    ex("Hunter.drafted = true; Hunter.attack_target = Runner")
    assert HT.tick() == 0  # has a living target
    ex("Runner.dead = true; Hunter.command = 'WaitAttackTarget'")
    assert HT.tick() == 0  # dead target, but not idle yet (between shots)
    ex("Runner.dead = false; Hunter.attack_target = nil; Hunter.command = 'CmdDraftMode'")
    assert HT.tick() == 1 and orders(rt) == [21]  # the active one, though the grazer is closer
    ex("Runner.dead = true; Hunter.command = 'CmdDraftMode'; Hunter.attack_target = nil")
    assert HT.tick() == 0  # within retry_ms
    ex("Clock = 12000")
    assert HT.tick() == 1 and orders(rt) == [21, 20]  # only the grazer left in radius
    ex("Grazer.dead = true; Hunter.command = 'CmdDraftMode'; Hunter.attack_target = nil; Clock = 14000")
    assert HT.tick() == 0  # the last one is 90 m away: outside 2 x 25 m
    assert HT.stats().orders == 2


def test_leaves_a_survivor_skirmish_has_running_alone(mod):
    rt, AC = mod(SCENE)
    rt.execute("Hunter.ac_hunt_threats = true; Hunter.drafted = true; Hunter.command = 'CmdDraftMode'")
    AC.Skirmish.state.run[rt.globals().Hunter] = rt.table_from({})
    assert AC.HuntThreats.tick() == 0
    AC.Skirmish.state.run[rt.globals().Hunter] = None
    assert AC.HuntThreats.tick() == 1


def test_radius_scales_with_weapon_range(ht):
    rt, HT = ht
    g, ex = rt.globals(), rt.execute
    assert HT.radius(g.Hunter) == 50000  # bow 25 m x 2
    ex("Hunter.range = 50000")
    assert HT.radius(g.Hunter) == 100000  # railgun 50 m x 2
    ex("Hunter.range = 1500")
    assert HT.radius(g.Hunter) == 20000  # knife: the 20 m floor
    # With a railgun the 90 m bug is in reach.
    ex("Hunter.range = 50000; Hunter.ac_hunt_threats = true; Hunter.drafted = true; Hunter.command = 'CmdDraftMode';"
       "Grazer.dead = true; Runner.dead = true")
    assert HT.tick() == 1 and orders(rt) == [22]


def test_on_a_tower_hunts_only_within_weapon_range(ht):
    rt, HT = ht
    g = rt.globals()
    rt.execute("Hunter.on_tower = HandleToObject[3]")  # any valid object
    assert HT.radius(g.Hunter) == 25000
    rt.execute("Hunter.on_tower = false")
    assert HT.radius(g.Hunter) == 50000
