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
Flags = {}
Archer.TryAttackTargetReason = function(self, r, t, flags)
  Attacks[#Attacks + 1] = t.handle; Flags[#Flags + 1] = flags
  self.attack_target = t; self.command = "WaitAttackTarget"; return true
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
    ex("Archer.sad_skirmish = true; Archer.attack_target = false; Bug.attack_target = Archer")
    assert SM.tick() == 0  # not drafted and not fighting (working): the game's AI decides
    ex("Archer.attack_target = Far; Bug.attack_target = nil")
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


@pytest.mark.parametrize("roll,pct", [("0", 93), ("n - 1", 98), ("nil", 95.5)])
def test_runs_towards_93_to_98_pct_of_range(sm, roll, pct):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + f"; Archer.Random = function(self, n) return {roll} end")
    reload(rt, 3000)
    assert SM.tick() == 1
    assert abs((8000 - g.Moves[1].x) - 25000 * pct / 100) <= 2  # from Bug, 8 m away


def test_stays_near_max_range_while_reloading(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Archer.Random = function(self, n) return n - 1 end; Far.at = { 90000, 0 }")
    reload(rt, 3000)
    ex("Bug.at = { 23300, 0 }")  # just over 93% of 25 m
    assert SM.tick() == 0
    ex("Bug.at = { 23200, 0 }")
    assert SM.tick() == 1
    # To 98%, not a full min_step: that would end out of firing range.
    assert abs((23200 - g.Moves[1].x) - 24500) <= 2
    ex("Archer.at = { -500, 0 }")  # 94.8%: on to the distance the run was for
    assert SM.tick() == 1 and len(g.Attacks) == 0
    ex("Archer.at = { -1300, 0 }")
    assert SM.tick() == 0
    assert list(g.Attacks.values()) == [20] and not SM.is_stepping(g.Archer)


def test_stops_to_shoot_when_reloaded_short_of_max_range(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Bug.at = { 18000, 0 }")
    reload(rt, 2000)
    assert SM.tick() == 1
    ex("Archer.at = { -2000, 0 }; Clock = Clock + 1700")  # 80% of range
    SM.tick()
    assert list(g.Attacks.values()) == [20]
    reload(rt, 0)
    assert SM.tick() == 0 and len(g.Moves) == 1  # ready: stands and shoots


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


# ---------------------------------------------------------------- undrafted, in combat

# Undrafted with Skirmish on, fighting (e.g. Fight back attackers); Bug is after her.
UNDRAFTED = ("Archer.sad_skirmish = true; Archer.drafted = false; Archer.command = 'WaitAttackTarget';"
             "Bug.attack_target = Archer")


def test_undrafted_survivors_skirmish_while_fighting(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(UNDRAFTED)
    reload(rt, 3000)
    assert SM.tick() == 1 and len(g.Moves) == 1 and SM.is_stepping(g.Archer)
    # The walk ends: the game puts her back to Idle (then work). Still chased and
    # reloading: run on.
    ex("Clock = 11000; Archer.command = 'Idle'; Archer.at = { -12000, 0 }; Bug.at = { -6000, 0 }")
    assert SM.tick() == 1 and len(g.Moves) == 2
    # Reloaded at the end of the next run: turn and fire.
    ex("Clock = 12700; Archer.command = 'CmdActivity'; Archer.at = { -20000, 0 }; Bug.at = { -10000, 0 }")
    SM.tick()
    assert list(g.Attacks.values()) == [20] and not SM.is_stepping(g.Archer)


def test_undrafted_survivors_not_in_a_fight_are_left_alone(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(UNDRAFTED + "; Archer.command = 'CmdActivity'; Archer.attack_target = false")
    reload(rt, 3000)
    assert SM.tick() == 0  # working, no target
    ex("Archer.command = 'WaitAttackTarget'; Archer.attack_target = Far; Archer.fleeing = true")
    assert SM.tick() == 0  # fleeing
    ex("Archer.fleeing = false")
    assert SM.tick() == 1
    ex("Archer.fleeing = true")
    SM.tick()  # started fleeing mid-run: the game's now
    assert not SM.is_stepping(g.Archer)


def test_fight_over_undrafted_are_not_put_in_draft_mode(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(UNDRAFTED)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Bug.dead = true; Far.dead = true")
    SM.tick()
    assert g.Archer.command == "CmdGotoPos" and not SM.is_stepping(g.Archer)


# ---------------------------------------------------------------- towers

TOWER = """
g_Classes.FortificationTower = {}
local function tower(handle, x, y)
  local t = make("FortificationTower", handle, { at = { x, y }, on = {} })
  t.GetPos = function(self) return point(self.at[1], self.at[2], 0) end
  t.GetSpotBeginIndex = function(self, name) return name == "Slab" and 3 or -1 end
  t.GetSpotLocPos = function(self, idx) return point(self.at[1] + 100, self.at[2], 3000) end
  t.IsManuallyInteractable = function(self, h) return not self.broken and "Climb" end
  t.GetSupportedUnits = function(self) return self.on end
  return t
end
Tower = tower(30, -10000, 5000)
Towers = { Tower }
function MapGet(pt, r, cls) return Towers end
"""


def test_runs_up_a_vacant_tower_nearby(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER + "; Archer.attack_target = Bug")
    reload(rt, 0)
    assert SM.tick() == 0 and len(g.Moves) == 0  # drafted, nothing to run from: stays put
    reload(rt, 3000)  # fired, Bug (8 m) after her: the run heads up the tower
    assert SM.tick() == 1 and len(g.Moves) == 1
    assert (g.Moves[1].x, g.Moves[1].y) == (-9900, 5000)  # its Slab spot
    assert SM.stats().tower_trips == 1 and SM.is_stepping(g.Archer)
    ex("Clock = 11000; Archer.at = { -5000, 2000 }; Bug.at = { 2000, 0 }")
    assert SM.tick() == 1 and len(g.Attacks) == 0  # on the way, still reloading
    ex("Clock = 13000; Archer.at = { -9900, 5000 }; Archer.on_tower = Tower; Archer.command = 'CmdDraftMode'")
    SM.tick()  # on top: turn and fire
    assert list(g.Attacks.values()) == [20] and not SM.is_stepping(g.Archer)


def test_the_usual_rules_end_a_run_to_a_tower_but_not_near_the_top(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 12700; Archer.at = { -8000, 4000 }")  # ready, 2 m from the top: finish the climb
    assert SM.tick() == 1 and len(g.Attacks) == 0
    ex("Archer.at = { -5000, 2000 }")  # ready, halfway: turn and fire as on any run
    SM.tick()
    assert list(g.Attacks.values()) == [20] and not SM.is_stepping(g.Archer)


def test_steps_back_towards_a_tower(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(CROWDED + TOWER)
    reload(rt, 3000)
    assert SM.tick() == 1
    m = g.Moves[1]
    d = (9900 ** 2 + 5000 ** 2) ** 0.5
    assert abs(m.x + 9900 * 4000 / d) <= 2 and abs(m.y - 5000 * 4000 / d) <= 2  # 4 m its way
    assert SM.stats().tower_trips == 0  # not up it yet
    ex("Tower.at = { -3000, 1000 }")  # a tower within a step: up it
    SM.state.run[g.Archer] = None
    ex("Archer.command = 'WaitAttackTarget'")
    assert SM.tick() == 1 and (g.Moves[2].x, g.Moves[2].y) == (-2900, 1000)
    assert SM.stats().tower_trips == 1


def test_holds_the_tower(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER + "; Archer.on_tower = Tower; Bug.at = { 3000, 0 }")
    reload(rt, 3000)
    assert SM.tick() == 0 and len(g.Moves) == 0  # chased, crowded, reloading: stays put


def test_occupied_far_or_broken_towers_are_not_climbed(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER + "; Tower.on = { HandleToObject[2] }")
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().tower_trips == 0  # someone's on it: runs as before
    ex("Tower.on = {}; Tower.at = { -30000, 0 }")
    assert SM.pick_tower(g.Archer, rt.eval("{ x = 0, y = 0 }"), rt.eval("{}"))[0] is None
    ex("Tower.at = { -10000, 5000 }")
    assert SM.pick_tower(g.Archer, rt.eval("{ x = 0, y = 0 }"), rt.eval("{}"))[0].handle == 30
    ex("Tower.broken = true")
    assert SM.pick_tower(g.Archer, rt.eval("{ x = 0, y = 0 }"), rt.eval("{}"))[0] is None


def test_a_tower_another_survivor_is_heading_for_is_taken(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(TOWER)
    assert SM.tower_free(g.Tower, g.Archer)
    SM.state.run[g.HandleToObject[2]] = rt.eval("{ tower = Tower }")
    assert not SM.tower_free(g.Tower, g.Archer)
    SM.state.run[g.HandleToObject[2]] = None
    ex("HandleToObject[2].on_tower = Tower")
    assert not SM.tower_free(g.Tower, g.Archer)


def test_a_tower_past_the_bugs_is_not_climbed(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER + "; Tower.at = { 15000, 0 }")  # behind Bug (8 m out)
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().tower_trips == 0


def test_a_tower_they_could_not_get_up_is_skipped_for_a_while(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + TOWER)
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().tower_trips == 1
    ex("Archer.command = 'CmdDraftMode'; Archer.at = { -3000, 1000 }")  # stopped short
    SM.tick()
    assert list(g.Attacks.values()) == [20]
    assert SM.tick() == 1 and SM.stats().tower_trips == 1  # an ordinary run, not up it again ...
    ex("Clock = 21000; Archer.command = 'WaitAttackTarget'")
    SM.state.run[g.Archer] = None
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().tower_trips == 2  # ... until tower_retry_ms


def test_towers_setting_off(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    SM.Config.towers = False
    ex(FIGHTING + TOWER)
    reload(rt, 3000)
    assert SM.tick() == 1 and g.Moves[1].y == 0 and SM.stats().tower_trips == 0


def test_undrafted_fighters_climb_too(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(UNDRAFTED + TOWER)
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().tower_trips == 1
    ex("Archer.on_tower = Tower; Archer.command = 'Idle'; Archer.at = { -9900, 5000 }")
    SM.tick()
    assert list(g.Attacks.values()) == [20]


# The game's own combat would walk them off the tower (move away, around, knife).
MOVES = """
g_Classes.Human.CanMoveInCombat = function(self) return not self.drafted or self.forced end
Resources.Bow = { AttackType = "ranged" }
g_Classes.Human.GetAttackWeapons = function(self) return "Bow", "Knife" end
Archer.GetAttackWeapons = nil
"""


def test_the_game_does_not_move_them_off_their_tower(mod):
    rt, AC = mod(SCENE + MOVES)
    SM = AC.Skirmish
    g, ex = rt.globals(), rt.execute
    ex(TOWER)
    can_move = rt.eval("function(u) return u:CanMoveInCombat() end")
    ex("Archer.drafted = false")
    assert can_move(g.Archer)  # toggle off: the game's answer
    ex("Archer.sad_skirmish = true")
    assert can_move(g.Archer)  # not on a tower
    ex("Archer.on_tower = Tower")
    assert not can_move(g.Archer)
    ex("Archer.drafted = true; Archer.forced = true")
    assert not can_move(g.Archer)  # force aggression doesn't take them down either
    SM.Config.towers = False
    assert can_move(g.Archer)
    SM.Config.towers = True
    # Wrapped once, however often install runs.
    first = g.g_Classes.Human.CanMoveInCombat
    assert SM.install() and SM.install()
    assert rt.eval("rawequal")(g.g_Classes.Human.CanMoveInCombat, first)


def test_no_knife_on_a_tower(mod):
    rt, AC = mod(SCENE + MOVES)
    g, ex = rt.globals(), rt.execute
    ex(TOWER)
    weapons = lambda: list(rt.eval("{ Archer:GetAttackWeapons() }").values())
    ex("Archer.sad_skirmish = true")
    assert weapons() == ["Bow", "Knife"]
    ex("Archer.on_tower = Tower")
    assert weapons() == ["Bow"]


# A skilled survivor's laser pistol: 1.3 s between shots.
PISTOL = FIGHTING + "; Archer.GetWeaponAttackCooldown = function(self, def) return self.cooldown or 1300 end"


def test_a_fast_weapon_falls_back_over_several_shots(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(PISTOL + "; Bug.at = { 18000, 0 }")
    reload(rt, 0)
    assert SM.tick() == 0  # ready: fires first
    reload(rt, 600)  # less than min_run_ms: a slow weapon would stand here
    assert SM.tick() == 1 and len(g.Moves) == 1 and SM.stats().fall_backs == 1
    ex("Clock = Clock + 1250")  # reloaded long ago, still falling back
    assert SM.tick() == 1 and len(g.Attacks) == 0
    ex("Clock = Clock + 250")
    assert SM.tick() == 0 and list(g.Attacks.values()) == [20]
    ex("Clock = Clock + 1000")
    reload(rt, 1300)
    assert SM.tick() == 0 and len(g.Moves) == 1  # stands and shoots for stand_ms
    ex("Clock = Clock + 1000")
    reload(rt, 1300)
    assert SM.tick() == 1 and len(g.Moves) == 2


def test_a_slow_weapon_does_not_skip_shots(sm):
    rt, SM = sm
    rt.execute(PISTOL + "; Archer.cooldown = 4000")
    reload(rt, 600)
    assert SM.tick() == 0
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().fall_backs == 0


def test_a_fast_weapon_steps_back_from_a_crowding_bug(sm):
    rt, SM = sm
    rt.execute(PISTOL + "; Bug.attack_target = HandleToObject[2]; Bug.at = { 3000, 0 }")
    reload(rt, 600)
    assert SM.tick() == 1 and SM.stats().back_steps == 1
    rt.execute("Clock = Clock + 1500")
    assert SM.tick() == 0 and list(rt.globals().Attacks.values()) == [20]


def test_a_blocked_way_is_swapped_for_an_open_one(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Archer.IsCloserWalkDist = function(self, p, max) return p[2] > 5000 end")
    reload(rt, 3000)
    assert SM.tick() == 1
    assert g.Moves[1].y > 5000 and g.Moves[1].x < 0


def test_with_no_way_out_they_stand_and_shoot(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex("Searches = 0;" + FIGHTING
       + "; Archer.IsCloserWalkDist = function() Searches = Searches + 1; return false end")
    reload(rt, 5000)
    assert SM.tick() == 0 and len(g.Moves) == 0 and g.Archer.command == "WaitAttackTarget"
    n = g.Searches
    assert SM.tick() == 0 and g.Searches == n  # doesn't search again right away
    ex("Archer.IsCloserWalkDist = nil; Clock = Clock + 1000")
    assert SM.tick() == 1


def test_a_fast_weapon_fires_once_then_falls_back_from_a_close_pursuer(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(PISTOL)  # Bug at 8 m: within 60% of 25 m
    reload(rt, 1700)
    assert SM.tick() == 1
    ex("Clock = Clock + 1500")
    assert SM.tick() == 0 and len(g.Attacks) == 1  # stops with 200 ms of reload left
    assert SM.tick() == 0 and len(g.Moves) == 1  # hasn't fired yet: stays
    ex("Clock = Clock + 400")
    reload(rt, 1300)  # fired
    assert SM.tick() == 1 and len(g.Moves) == 2


def test_a_bug_charging_in_counts_as_a_pursuer(sm):
    rt, SM = sm
    ex = rt.execute
    ex(FIGHTING + "; Bug.attack_target = nil; Bug.forced_aggression_target = HandleToObject[2]")
    reload(rt, 3000)
    assert SM.tick() == 0  # charging at someone else
    ex("Bug.forced_aggression_target = Archer; Bug.command = 'WaitAttackTarget'")
    assert SM.tick() == 0  # a leftover target, not a charge
    ex("Bug.command = 'CmdForcedApproach'")
    assert SM.tick() == 1
    ex("Bug.attack_target = HandleToObject[2]")
    assert SM.quarry(rt.globals().Bug).handle == 2  # noticed someone else on the way


def test_turns_on_a_close_pursuer_while_chasing_another(sm):
    rt, SM = sm
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)  # after Far (20 m), Bug at 8 m is after her
    reload(rt, 0)  # chasing: the weapon has long been ready
    ex("Far.command = 'Flee'")
    assert SM.tick() == 0
    assert list(g.Attacks.values()) == [20] and SM.stats().defends == 1
    assert SM.tick() == 0 and len(g.Attacks) == 1  # already on it


@pytest.mark.parametrize("change", [
    "Bug.at = { 16000, 0 }",  # not that close yet
    "Bug.attack_target = HandleToObject[2]",  # after someone else
    "Archer.command = 'CmdGotoPos'",  # the player's order
    "Archer.attack_target = nil",  # between two steps of an attack
    "Far.at = { 9000, 0 }; Far.attack_target = Archer",  # shooting another pursuer as close
])
def test_keeps_her_target_otherwise(sm, change):
    rt, SM = sm
    rt.execute(FIGHTING + "; " + change)
    reload(rt, 0)
    assert SM.tick() == 0 and len(rt.globals().Attacks) == 0


# Enemies with weapons, and a sight test: a Wall (circle) blocks the line in 2D.
COVER = """
Resources.Rail = { AttackType = "ranged", AttackRange = 50000 }
Resources.Spike = { AttackType = "ranged", AttackRange = 14000 }
Resources.Beam = { AttackType = "ranged", AttackRange = 30000, AffectedByCover = false }
Wall = { 1e9, 0, 1 }
Looks = 0
-- The wall is a tree.
MapGet = function(p, r, class)
  return class == "Tree" and { { GetPos = function() return point(Wall[1], Wall[2], 0) end } } or {}
end
terrain = { GetHeight = function() return 0 end }
function TestPointsLOS(list, from)
  Looks = Looks + 1
  local seen = {}
  for _, p in ipairs(list) do
    local dx, dy = p[1] - from[1], p[2] - from[2]
    local t = ((Wall[1] - from[1]) * dx + (Wall[2] - from[2]) * dy) / (dx * dx + dy * dy)
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local ex, ey = from[1] + dx * t - Wall[1], from[2] + dy * t - Wall[2]
    if ex * ex + ey * ey > Wall[3] * Wall[3] then seen[#seen + 1] = p end
  end
  return seen
end
local function arm(e, w)
  e.GetAttackWeapons = function() return w end
  e.GetAttackRange = function(self, def) return (def or Resources[w]).AttackRange end
  e.GetSpotBeginIndex = function() return 0 end
  e.GetSpotLocPos = function(self) return point(self.at[1], self.at[2], 1500) end
end
Arm = arm
arm(Bug, "Rail"); arm(Far, "Rail")
Far.at = { 90000, 0 }
Bug.at = { 20000, 0 }
Archer.attack_target = Bug
"""


@pytest.fixture
def cover(sm):
    sm[0].execute(COVER)
    return sm


def test_does_not_back_away_from_an_enemy_that_outranges_them(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 3000)
    assert SM.tick() == 0 and len(g.Moves) == 0  # no cover around: stands and shoots
    ex("Resources.Rail.AttackRange = 25000; Clock = 20000")
    reload(rt, 3000)
    assert SM.tick() == 0 and len(g.Moves) == 0  # an even match: same
    ex("Resources.Rail.AttackRange = 24000")
    assert SM.tick() == 1 and SM.stats().steps_back == 1  # outranged: kites


def test_takes_cover_and_goes_on_shooting_the_same_enemy(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Wall = { 1000, 2000, 700 }")  # a trunk close by
    reload(rt, 3000)
    assert SM.tick() == 1 and len(g.Moves) == 1 and SM.stats().cover_trips == 1
    assert SM.stats().steps_back == 0 and SM.is_stepping(g.Archer)
    m = g.Moves[1]
    # Part of the body is hidden there, and the eyes have a clear line.
    spot, shooter = rt.table_from({"x": m.x, "y": m.y}), rt.eval(
        "{ { pos = { x = 20000, y = 0 }, muzzle = point(20000, 0, 1500) } }")
    assert 0 < SM.exposure(spot, 0, shooter) <= 70
    assert len(g.TestPointsLOS(rt.eval(f"{{ point({m.x}, {m.y}, 1550) }}"), rt.eval("point(20000, 0, 1500)"))) == 1
    assert SM.tick() == 1 and len(g.Moves) == 1  # on the way
    # A closer enemy turns up (out of sight from there, maybe): still shoots the one she picked.
    ex(f"Archer.at = {{ {m.x}, {m.y} }}; Archer.command = 'CmdDraftMode'; Far.at = {{ 15000, 0 }}; Archer.bow_next = 0")
    assert SM.tick() == 0 and list(g.Attacks.values()) == [20]
    ex("Clock = 20000; Archer.bow_next = Clock + 3000; Far.at = { 90000, 0 }")
    assert SM.tick() == 0 and len(g.Moves) == 1  # in cover: stays


def test_cover_fully_hiding_them_is_no_good_while_shooting(cover):
    rt, SM = cover
    g = rt.globals()
    # A wide wall right before the shooter: hides everything or, further out, nothing.
    rt.execute(FIGHTING + "; Wall = { 19000, 60000, 59000 }; Archer.at = { 0, 0 }")
    reload(rt, 3000)
    SM.tick()
    for m in g.Moves.values():
        assert len(g.TestPointsLOS(rt.eval(f"{{ point({m.x}, {m.y}, 1550) }}"), rt.eval("point(20000, 0, 1500)"))) == 1


def test_idle_and_out_of_range_of_a_sniper_hides_altogether(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Archer.command = 'CmdDraftMode'; Archer.attack_target = nil;"
       "Bug.at = { 40000, 0 }; Wall = { 2000, 3000, 1500 }")
    assert SM.tick() == 1
    m = g.Moves[1]
    shooter = rt.eval("{ { pos = { x = 40000, y = 0 }, muzzle = point(40000, 0, 1500) } }")
    assert SM.exposure(rt.table_from({"x": m.x, "y": m.y}), 0, shooter) == 0


def test_does_not_stop_closing_in_on_a_sniper(cover):
    rt, SM = cover
    rt.execute(FIGHTING + "; Bug.at = { 40000, 0 }; Wall = { 2000, 3000, 1500 }")  # weapon ready, walking up
    assert SM.tick() == 0 and len(rt.globals().Moves) == 0


def test_no_cover_from_weapons_that_ignore_it(cover):
    rt, SM = cover
    rt.execute(FIGHTING + "; Arm(Bug, 'Beam'); Wall = { 1000, 2000, 700 }")
    reload(rt, 3000)
    assert SM.tick() == 0 and len(rt.globals().Moves) == 0


def test_takes_cover_from_a_flying_shooter_they_outrange(cover):
    rt, SM = cover
    ex = rt.execute
    ex(FIGHTING + "; Arm(Bug, 'Spike'); Bug.at = { 12000, 0 }; Bug.flying = true; Wall = { 1000, 2000, 700 }")
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().cover_trips == 1 and SM.stats().steps_back == 0


def test_a_bug_too_close_ends_the_way_to_cover(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Wall = { 1000, 2000, 700 }")
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().cover_trips == 1
    ex("Far.GetAttackWeapons = nil; Far.at = { 9000, 0 }; Far.attack_target = Archer")
    SM.tick()
    assert SM.tick() == 1 and SM.stats().steps_back == 1  # kites that one instead


def test_looks_for_cover_only_every_so_often(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING)
    reload(rt, 9000)
    SM.tick()
    looks = g.Looks
    assert looks > 0
    ex("Clock = 12000")
    SM.tick()
    assert g.Looks == looks
    ex("Clock = 13000")
    SM.tick()
    assert g.Looks > looks


def test_without_the_sight_test_they_stand_and_shoot(cover):
    rt, SM = cover
    rt.execute(FIGHTING + "; TestPointsLOS = nil; Wall = { 1000, 2000, 700 }")
    reload(rt, 3000)
    assert SM.tick() == 0


def test_fast_weapon_one_shot_inside_a_shooters_range(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(FIGHTING + "; Arm(Bug, 'Spike'); Bug.at = { 14500, 0 }; Archer.GetAttackRange = function() return 20000 end;"
       "Resources.Bow.AttackRange = 20000; Archer.GetWeaponAttackCooldown = function() return 800 end")
    AC = SM  # 14.5 m: past near_pct (12 m), but within the spike's 14 m + 1
    AC.state.stood[g.Archer] = 9500
    AC.state.next_at[g.Archer] = 9600
    reload(rt, 700)
    assert SM.tick() == 1 and SM.stats().fall_backs == 1
    AC.state.run[g.Archer] = None
    ex("Archer.command = 'WaitAttackTarget'; Bug.at = { 15500, 0 }")
    assert SM.tick() == 0  # outside it: the usual stand


@pytest.mark.parametrize("kind", ["Tree", "Bush"])
@pytest.mark.parametrize("trunk", [(-10000, 1000), (-3000, -12000), (3000, 9000)])
def test_finds_the_edge_of_a_thin_trunk_far_off(cover, trunk, kind):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    x, y = trunk
    ex(FIGHTING + f"; Wall = {{ {x}, {y}, 250 }}; Bug.at = {{ 12000, 0 }};"
       f"local get = MapGet; MapGet = function(p, r, class) return class == '{kind}' and get(p, r, 'Tree') or {{}} end")
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().cover_trips == 1
    m = g.Moves[1]
    assert abs(m.x - x) < 2000 and abs(m.y - y) < 2000
    shooter = rt.eval("{ { pos = { x = 12000, y = 0 }, muzzle = point(12000, 0, 1500) } }")
    assert SM.exposure(rt.table_from({"x": m.x, "y": m.y}), 0, shooter) <= 70
    assert len(g.TestPointsLOS(rt.eval(f"{{ point({m.x}, {m.y}, 1550) }}"), rt.eval("point(12000, 0, 1500)"))) == 1


def test_looks_for_trees_and_bushes_only_within_30_m(cover):
    rt, SM = cover
    rt.execute(FIGHTING + "; Asked = {}; MapGet = function(p, r, class) Asked[class] = r; return {} end")
    reload(rt, 3000)
    assert SM.tick() == 0 and len(rt.globals().Moves) == 0  # nothing to hide at: stands and shoots
    asked = dict(rt.globals().Asked.items())
    assert asked.pop("FortificationTower", None) is None
    assert asked == {"Tree": 30000, "Bush": 30000}
    assert rt.globals().Looks == 1  # and that costs next to nothing


LONG_WAY = (FIGHTING + "; Wall = { 3000, 14000, 250 }; Archer.at = { 0, 0 };"
            "local try = Archer.TryAttackTargetReason;"
            "Archer.TryAttackTargetReason = function(self, ...) self.command_thread = {}; return try(self, ...) end;"
            "local go = Archer.TrySetCommandImportance;"
            "Archer.TrySetCommandImportance = function(self, ...) self.command_thread = {}; return go(self, ...) end")


def on_the_way(rt, SM):
    """Just fired, sets off for the tree 14 m away; the weapon gets ready 6 m on."""
    rt.execute(LONG_WAY)
    reload(rt, 3000)
    assert SM.tick() == 1 and SM.stats().cover_trips == 1
    rt.execute("Clock = 12700; Archer.at = { 0, 6000 }")


def test_fires_on_the_way_to_far_cover_then_goes_on(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(LONG_WAY)
    reload(rt, 3000)
    assert SM.tick() == 1
    ex("Clock = 11500; Archer.at = { 0, 3000 }")
    assert SM.tick() == 1 and len(g.Attacks) == 0  # still reloading: keeps going
    ex("Clock = 12700; Archer.at = { 0, 6000 }")
    assert SM.tick() == 0 and list(g.Attacks.values()) == [20] and SM.stats().cover_shots == 1
    ex("Clock = 13000")
    assert SM.tick() == 0 and len(g.Moves) == 1  # about to fire
    reload(rt, 3000)
    assert SM.tick() == 1 and len(g.Moves) == 2  # fired: on to the same spot
    assert (g.Moves[2].x, g.Moves[2].y) == (g.Moves[1].x, g.Moves[1].y)
    assert SM.stats().cover_trips == 1
    # Nearly there: gets into cover before firing.
    ex("Clock = 16000; Archer.at = { Moves[1].x, Moves[1].y - 2000 }")
    assert SM.tick() == 1 and len(g.Attacks) == 1


def test_no_stop_on_the_way_without_a_clear_shot(cover):
    rt, SM = cover
    on_the_way(rt, SM)
    rt.execute("Wall = { 10000, 3000, 1000 }")
    assert SM.tick() == 1 and len(rt.globals().Attacks) == 0


def test_goes_on_to_cover_when_the_shot_does_not_come(cover):
    rt, SM = cover
    on_the_way(rt, SM)
    assert SM.tick() == 0
    rt.execute("Clock = 14600")
    assert SM.tick() == 0 and len(rt.globals().Moves) == 1
    rt.execute("Clock = 14800")
    assert SM.tick() == 1 and len(rt.globals().Moves) == 2
    rt.execute("Clock = 15100")
    assert SM.tick() == 1 and len(rt.globals().Attacks) == 1  # no stop and go


def test_a_players_order_ends_the_way_to_cover(cover):
    rt, SM = cover
    g = rt.globals()
    on_the_way(rt, SM)
    assert SM.tick() == 0
    rt.execute("Archer.command_thread = {}; Archer.command = 'WaitAttackTarget'; AdvancedCombat = nil")
    reload(rt, 3000)
    rt.execute("Clock = 12750")
    assert SM.tick() == 0 and len(g.Moves) == 1


def test_a_fast_weapon_skips_shots_on_the_way_to_cover(cover):
    rt, SM = cover
    g, ex = rt.globals(), rt.execute
    ex(LONG_WAY + "; Archer.GetWeaponAttackCooldown = function() return 600 end")
    reload(rt, 600)
    assert SM.tick() == 1
    ex("Clock = 11000; Archer.at = { 0, 3000 }")
    assert SM.tick() == 1 and len(g.Attacks) == 0  # ready, but keeps running for 1.5 s
    ex("Clock = 11500; Archer.at = { 0, 5000 }")
    assert SM.tick() == 0 and len(g.Attacks) == 1
    reload(rt, 600)
    assert SM.tick() == 1 and len(g.Moves) == 2  # one shot, then on
