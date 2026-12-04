"""Skirmish: drafted ranged survivors with the toggle on run while reloading,
then turn and fire at the closest enemy."""

import pytest

SCENE = r"""
g_Classes.Human.UnitRestrictions = { { id = "allow_counter_strike" } }
g_Classes.Skarabei = {}
local function enemy(handle, name, x)
  local e = make("Skarabei", handle, { Name = name, command = "CmdForcedApproach", at = { x, 0 } })
  e.IsDead = function(self) return self.dead end
  e.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
  return e
end
Bug = enemy(20, "Bug", 8000)
Far = enemy(21, "Far", 20000)
g_NotificationObjs = { AnimalAttack = { Bug, Far } }
Archer = HandleToObject[1]
Archer.at = { 0, 0 }
Archer.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
Archer.IsManuallyControlled = function(self) return self.drafted end
Archer.GetAttackRange = function(self) return 25000 end
Archer.IsSkillForbidden = function(self, k) return false end
Attacks = {}
Archer.TryAttackTargetReason = function(self, r, t)
  Attacks[#Attacks + 1] = t.handle; self.attack_target = t; self.command = "WaitAttackTarget"; return true
end
Moves = {}
Archer.TrySetCommandImportance = function(self, imp, cmd, p)
  if cmd == "CmdGotoPos" then Moves[#Moves + 1] = { x = p[1], y = p[2] } end
  self.command = cmd; return true
end
Archer.attack_target = Far
-- A bow and a knife; the knife's timer is what weapon_next_attack shows after a stab.
Resources = { Bow = { AttackType = "ranged" }, Knife = { AttackType = "melee" } }
Archer.GetAttackWeapons = function(self) return "Bow", "Knife" end
Archer.GetNextAttackTime = function(self, w) return w == "Bow" and self.bow_next or 0 end
Clock = 10000
function GameTime() return Clock end
function RealTime() return Clock end
"""

# Drafted, toggle on, standing and shooting at Far; Bug (8 m) is after her.
FIGHTING = ("Archer.sad_skirmish = true; Archer.drafted = true; Archer.command = 'WaitAttackTarget';"
            "Bug.attack_target = Archer")


@pytest.fixture
def sm(mod):
    rt, AC = mod(SCENE)
    return rt, AC.Skirmish


def reload(rt, ms):
    """The archer just fired: her weapon is ready again in `ms` game ms."""
    rt.execute(f"Archer.bow_next = Clock + {ms}")


def test_installs_the_toggle_once(sm):
    rt, SM = sm
    g = rt.globals()
    assert SM.install_restriction() and SM.install_restriction()
    restr = [r for r in g.g_Classes.Human.UnitRestrictions.values() if r.id == "sad_skirmish"]
    assert len(restr) == 1 and restr[0].condition(g.Archer) is True
    assert g.g_Classes.Human.sad_skirmish is False


def test_runs_only_while_reloading_with_a_pursuer_too_close(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    reload(rt, 3000)
    assert SM.tick() == 0  # toggle off
    ex("Archer.sad_skirmish = true")
    assert SM.tick() == 0  # not drafted: the game's AI decides
    ex("Archer.drafted = true; Archer.command = 'WaitAttackTarget'; Bug.attack_target = HandleToObject[2]")
    assert SM.tick() == 0  # the bug is after someone else
    ex("Bug.command = 'Idle'; Bug.attack_target = Archer")
    assert SM.tick() == 0  # idle bugs are ignored
    ex("Bug.command = 'CmdForcedApproach'; Archer.Movement = 45000")
    assert SM.tick() == 0  # slowed: holds ground
    ex("Archer.Movement = 100000")
    reload(rt, 0)
    assert SM.tick() == 0  # weapon ready: stand and shoot
    reload(rt, 500)
    assert SM.tick() == 0  # almost reloaded: not worth a run (min_run_ms)
    reload(rt, 3000)
    assert SM.tick() == 1 and len(g.Moves) == 1
    # Away from Bug (8 m, weighs most) and Far (20 m), both on the +x side.
    assert g.Moves[1].x < -10000 and g.Moves[1].y == 0
    assert SM.is_stepping(g.Archer) and SM.stats().steps_back == 1


def test_turns_and_fires_at_the_closest_enemy_once_reloaded(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 11000; Archer.at = { -4000, 0 }")  # bug 12 m back: still in the danger band
    assert SM.tick() == 1 and len(g.Attacks) == 0  # still reloading: keeps running
    ex("Clock = 12700; Archer.at = { -5000, 0 }")  # 300 ms left: inside lead_ms, bug 13 m back
    SM.tick()
    assert list(g.Attacks.values()) == [20]  # the closest (Bug), not her old target (Far)
    assert not SM.is_stepping(g.Archer) and g.Archer.command == "WaitAttackTarget"
    # Fired again: run again.
    reload(rt, 3000)
    ex("Bug.at = { 0, 0 }")
    assert SM.tick() == 1 and len(g.Moves) == 2


def test_keeps_running_with_a_pursuer_at_her_heels_but_not_forever(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 12700; Bug.at = { -2000, 0 }; Archer.at = { -5000, 0 }")  # ready, bug 3 m behind
    assert SM.tick() == 1 and len(g.Attacks) == 0  # heels: keep running
    ex("Clock = 13500")
    assert SM.tick() == 1 and len(g.Attacks) == 0  # 800 ms past ready: still within the grace
    ex("Clock = 14200")
    SM.tick()  # 1.5 s past ready: turns and fires anyway
    assert list(g.Attacks.values()) == [20] and SM.stats().pinned == 1


def test_stops_when_no_pursuer_is_close_any_more(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 10500; Bug.attack_target = HandleToObject[2]")  # turned on someone else
    SM.tick()
    assert not SM.is_stepping(g.Archer) and list(g.Attacks.values()) == [20]


def test_runs_on_at_the_end_of_a_run_while_still_chased(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 11000; Archer.command = 'CmdDraftMode'; Archer.at = { -12000, 0 }; Bug.at = { -6000, 0 }")
    assert SM.tick() == 1 and len(g.Moves) == 2 and len(g.Attacks) == 0


def test_fight_over_and_player_orders_end_a_run(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Archer.command = 'CmdAttack'")  # the player gave her an order mid-run
    SM.tick()
    assert not SM.is_stepping(g.Archer) and len(g.Attacks) == 0
    ex("Archer.command = 'WaitAttackTarget'")
    assert SM.tick() == 1
    ex("Bug.dead = true; Far.dead = true")
    SM.tick()  # no enemies left: stops where she is
    assert g.Archer.command == "CmdDraftMode" and not SM.is_stepping(g.Archer)


def test_slowed_mid_run_stands_and_fights(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Archer.Movement = 45000")
    SM.tick()
    assert not SM.is_stepping(g.Archer) and list(g.Attacks.values()) == [20]


def test_melee_fighters_are_left_alone(sm):
    rt, SM = sm
    rt.execute(FIGHTING + "; Archer.GetAttackRange = function() return 1500 end")
    reload(rt, 3000)
    assert SM.tick() == 0


def test_reload_is_the_ranged_weapons_not_the_last_weapons(sm):
    rt, SM = sm
    g = rt.globals()
    rt.execute("Archer.bow_next = Clock + 2000; Archer.weapon_next_attack = Clock + 9000")
    assert SM.ranged_weapon(g.Archer) == "Bow" and SM.reload_left(g.Archer) == 2000
    rt.execute("Archer.GetNextAttackTime = nil")  # older builds: fall back to the field
    assert SM.reload_left(g.Archer) == 9000


ALLY = """
Ally = HandleToObject[2]
Ally.IsManuallyControlled = function(self) return true end
Ally.GetAttackRange = function(self) return 25000 end
Ally.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
"""


def test_runs_into_an_allys_firing_range(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    # Straight away is -x; the ally stands off to the +y side, 28 m out: a 30 degree
    # turn ends 20.5 m from them, inside 90% of their 25 m range.
    ex(FIGHTING + ALLY + "; Ally.at = { -10000, 28000 }")
    reload(rt, 3000)
    assert SM.tick() == 1
    m = g.Moves[1]
    assert m.x < -10000 and m.y > 5000
    assert ((m.x + 10000) ** 2 + (m.y - 28000) ** 2) ** 0.5 <= 22500
    assert SM.stats().covered_runs == 1


def test_runs_straight_away_when_cut_off_from_allies(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + ALLY + "; Ally.at = { 30000, 0 }")  # beyond the bugs
    reload(rt, 3000)
    assert SM.tick() == 1 and g.Moves[1].y == 0 and SM.stats().covered_runs == 0


def test_no_ally_cover_setting_runs_straight(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    SM.Config.ally_cover = False
    ex(FIGHTING + ALLY + "; Ally.at = { -10000, 28000 }")
    reload(rt, 3000)
    assert SM.tick() == 1 and g.Moves[1].y == 0


def test_a_path_past_an_enemy_is_not_taken(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    # A third bug stands on the covered 30 degree path, 9.5 m out.
    ex(FIGHTING + ALLY + """; Ally.at = { -10000, 28000 }
      Blocker = make("Skarabei", 23, { Name = "Blocker", command = "CmdForcedApproach", at = { -8200, 4700 } })
      Blocker.IsDead = function(self) return false end
      Blocker.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
      table.insert(g_NotificationObjs.AnimalAttack, Blocker)""")
    reload(rt, 3000)
    assert SM.tick() == 1
    m = g.Moves[1]
    # Whatever it chose, the path keeps 5 m from the blocker beyond its first fifth.
    bx, by = -8200, 4700
    for i in range(20, 101):
        px, py = m.x * i / 100, m.y * i / 100
        assert ((px - bx) ** 2 + (py - by) ** 2) ** 0.5 >= 5000


# Drafted, toggle on, standing and shooting; Bug charges past 3 m away, after someone else.
CROWDED = ("Archer.sad_skirmish = true; Archer.drafted = true; Archer.command = 'WaitAttackTarget';"
           "Bug.attack_target = HandleToObject[2]; Bug.at = { 3000, 0 }")


def test_steps_back_from_a_bug_too_close_that_is_after_someone_else(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(CROWDED)
    reload(rt, 0)
    assert SM.tick() == 0  # weapon ready: stand and shoot
    reload(rt, 3000)
    assert SM.tick() == 1 and len(g.Moves) == 1
    m = g.Moves[1]
    assert m.x < 0 and abs(((m.x ** 2 + m.y ** 2) ** 0.5) - 4000) <= 2  # a 4 m step, away from it
    assert SM.is_stepping(g.Archer) and SM.stats().back_steps == 1 and SM.stats().steps_back == 0
    ex("Clock = 11000")
    assert SM.tick() == 1 and len(g.Attacks) == 0  # still stepping, still reloading
    ex("Archer.command = 'CmdDraftMode'; Archer.at = { -4000, 0 }")
    SM.tick()  # arrived: turn and fire at the closest
    assert list(g.Attacks.values()) == [20] and not SM.is_stepping(g.Archer)


def test_back_step_ends_when_the_weapon_is_ready(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(CROWDED)
    reload(rt, 1000)
    assert SM.tick() == 1
    ex("Clock = 10700")  # 300 ms left: inside lead_ms
    SM.tick()
    assert list(g.Attacks.values()) == [20]


def test_back_step_becomes_a_run_when_the_bug_turns_on_them(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(CROWDED)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Bug.attack_target = Archer; Archer.command = 'CmdDraftMode'; Archer.at = { -4000, 0 }; Clock = 10500")
    assert SM.tick() == 1 and len(g.Moves) == 2  # end of the step, chased and reloading: a full run
    m = g.Moves[2]
    assert ((m.x + 4000) ** 2 + m.y ** 2) ** 0.5 > 5000


def test_no_back_step_when_bugs_keep_their_distance(sm):
    rt, SM = sm
    rt.execute(CROWDED + "; Bug.at = { 7000, 0 }")  # 7 m, after someone else: not crowding
    reload(rt, 3000)
    assert SM.tick() == 0


def test_slowed_is_relative_to_their_normal_speed(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex("Archer.GetBase = function(self, prop) return 100000 end")
    ex("Archer.Movement = 80000")  # "It's dark": -20%, not slowed
    assert not SM.is_slow(g.Archer)
    ex("Archer.Movement = 49000")
    assert SM.is_slow(g.Archer)  # under 50% of 100%
    # Hardworking (+25%, a trait): normal is 125%, so slowed under 62.5%.
    ex("""Archer.modifications = { Movement = {
      { add = 25000, container = { class = "Trait", id = "Hardworking" } },
      { add = -20000, container = { class = "HappinessFactor", id = "Darkness" } } } }""")
    assert SM.normal_speed(g.Archer) == 125000
    ex("Archer.Movement = 60000")
    assert SM.is_slow(g.Archer)
    ex("Archer.Movement = 65000")
    assert not SM.is_slow(g.Archer)


def test_slowed_without_a_base_value_assumes_100_percent(sm):
    rt, SM = sm
    g = rt.globals()
    rt.execute("Archer.Movement = 45000")
    assert SM.normal_speed(g.Archer) == 100000 and SM.is_slow(g.Archer)


def test_a_survivor_piloting_a_mech_is_left_alone(sm):
    """The mech does the fighting; ordering the pilot would pull them out of it."""
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    ex("Archer.command = 'CmdOperateMech'; Archer.operated_mech = {}")
    reload(rt, 3000)
    assert SM.tick() == 0 and len(g.Moves) == 0
    assert len(SM.allies()) == 0  # not ally cover either: the pilot's own range doesn't count
    ex("Archer.operated_mech = false; Archer.command = 'WaitAttackTarget'")
    assert SM.tick() == 1  # out of the mech: Skirmish again
