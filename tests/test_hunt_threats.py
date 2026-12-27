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


# Drafted and sent after Runner (30 m) by the mod; every order is a new thread.
CHASING = """
Hunter.ac_hunt_threats = true; Hunter.drafted = true; Hunter.command = 'CmdDraftMode'
local try = Hunter.TryAttackTargetReason
Hunter.TryAttackTargetReason = function(self, r, t) self.command_thread = {}; return try(self, r, t) end
Hunter.TrySetCommandImportance = function(self, imp, cmd)
  self.command = cmd; self.command_thread = {}; self.attack_target = nil; return true
end
"""


def test_pursues_a_fleeing_target_until_another_threat_is_near(ht):
    rt, HT = ht
    ex = rt.execute
    ex(CHASING + "; Grazer.at = { 26000, 0 }")
    assert HT.tick() == 1 and orders(rt) == [21]
    ex("Runner.command = 'Flee'")
    for clock in (10250, 12500):
        ex(f"Clock = {clock}")
        assert HT.tick() == 0  # the grazer is out of range (25 m): goes on pursuing
    assert rt.globals().Hunter.attack_target.handle == 21
    ex("Grazer.at = { 24000, 0 }; Grazer.command = 'Flee'")
    assert HT.tick() == 0  # fleeing too: no reason to switch
    ex("Grazer.command = 'Idle'")
    assert HT.tick() == 1 and orders(rt) == [21, 20] and HT.stats().switched == 1


def test_switches_at_once_and_to_an_attacker_first(ht):
    rt, HT = ht
    rt.execute(CHASING)
    assert HT.tick() == 1
    rt.execute("Runner.command = 'Flee'; Distant.at = { 20000, 0 }")  # Grazer idles at 10 m
    assert HT.tick() == 1 and orders(rt) == [21, 22]  # within retry_ms


def test_shoots_a_fleeing_target_within_range(ht):
    rt, HT = ht
    rt.execute(CHASING)
    assert HT.tick() == 1
    rt.execute("Runner.command = 'Flee'; Runner.at = { 20000, 0 }")
    assert HT.tick() == 0 and orders(rt) == [21]


def test_keeps_a_fleeing_target_the_player_ordered(ht):
    rt, HT = ht
    rt.execute(CHASING)
    assert HT.tick() == 1
    # The player orders an attack on the very same bug.
    rt.execute("Hunter:TryAttackTargetReason('DirectOrder', Runner); Clock = 12000; Runner.command = 'Flee'")
    assert HT.tick() == 0 and orders(rt) == [21, 21]


@pytest.mark.parametrize("players", [True, False])
def test_a_skirmish_run_does_not_change_whose_target_it_is(mod, players):
    rt, AC = mod(SCENE)
    g, ex = rt.globals(), rt.execute
    ex(CHASING + "; Hunter.sad_skirmish = true")
    if players:
        ex("Hunter:TryAttackTargetReason('DirectOrder', Runner)")
    else:
        assert AC.HuntThreats.tick() == 1
    ex("Runner.at = { 20000, 0 }; Runner.attack_target = Hunter; Hunter.weapon_next_attack = Clock + 3000")
    assert AC.Skirmish.tick() == 1  # just fired: runs
    ex("Runner.at = { 30000, 0 }; Runner.command = 'Flee'; Runner.attack_target = nil; Clock = 12500")
    AC.Skirmish.tick()  # nothing after her any more: back on her target
    assert g.Hunter.attack_target.handle == 21
    AC.HuntThreats.tick()
    assert g.Hunter.attack_target.handle == (21 if players else 20)  # 20: the grazer at 10 m
