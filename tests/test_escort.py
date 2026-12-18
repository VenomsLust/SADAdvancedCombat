"""Escort: an undrafted battle drone, ordered from the right-click menu, follows a
survivor and attacks what goes for them. Drafted drones are left to the game."""

import pytest

SCENE = r"""
local handlers = {}
OnMsg = setmetatable({}, { __newindex = function(_, msg, fn)
  handlers[msg] = handlers[msg] or {}
  table.insert(handlers[msg], fn)
end })
function Msg(msg, ...) for _, fn in ipairs(handlers[msg] or {}) do fn(...) end end
function HandlerCount(msg) return #(handlers[msg] or {}) end
Clock = 10000
function GameTime() return Clock end

-- Presets and the menu's button helper.
DirectOrders = {}
Placed = 0
function PlaceObj(class, def) Placed = Placed + 1; DirectOrders[def.id] = def; return def end
function CreateDirectOrderButtons(defs, order, target)
  defs[#defs + 1] = { order_id = order.id, target = target, text = order:GetButtonText(nil, target) }
end
function Menu(unit, ...)
  local defs = {}
  Msg("GenerateDirectOrders", defs, unit, nil, { ... })
  return defs
end
function Press(unit, target)
  local b = Menu(unit, target)[1]
  if b then DirectOrders[b.order_id]:Activate(unit, b.target) end
  return b and b.text
end

-- Units with a position, and the parts of CommandObject the mod uses.
local imp = { CmdInterrupt = 40, WaitAttackTarget = 1 }
local function placed(o, x)
  o.at = x
  o.GetPos = function(self) return point(self.at, 0, 0) end
  o.IsDead = function(self) return self.dead end
  return o
end
local kind = IsKindOf
function IsKindOf(o, cls)
  return cls == "CombatQuadcopterBase" and o.class == "CombatQuadcopter" or kind(o, cls)
end
g_Classes.CombatQuadcopter = {
  GetMinMaxLeaderDist = function() return 1, 2 end,
  GetIPActivityCurrent = function(self) return self.current_activity or "Idle" end,
  IsAttackTarget = function() return true end,
}
function Drone(h, x)
  local d = placed(make("CombatQuadcopter", h, { command = "Idle", can_attack = true, player = UIPlayer }), x)
  d.robot_station = { handle = 900 + h, working = true }
  d.cur_imp = 0
  d.log, d.responses = {}, {}
  d.IsManuallyControlled = function(self) return self.drafted end
  d.CanSetCommand = function(self, c, i) return self.cur_imp <= (i or imp[c] or 0) end
  d.TrySetCommandImportance = function(self, i, c)
    if not self:CanSetCommand(c, i) then return end
    self.log[#self.log + 1] = c
    self.command, self.cur_imp = c, i or imp[c] or 0
    self.queue, self.goto_target = nil, nil
    self.attack_target = nil
    -- Ends at once; idle unless something is queued meanwhile (see QueueCommandImportance).
    if c == "CmdInterrupt" then self.command, self.cur_imp = "Idle", 0 end
    return true
  end
  d.TrySetCommand = function(self, c, p)
    local ok = self:TrySetCommandImportance(nil, c)
    if ok and c == "CmdGotoPos" then self.dest = p end
    return ok
  end
  d.QueueCommandImportance = function(self, i, c)
    if self.command == "Idle" then self.command, self.cur_imp = c, i else self.queue = { i, c } end
  end
  d.HasCommandsInQueue = function(self) return self.queue ~= nil end
  d.ClearCommandQueue = function(self) self.queue = nil end
  -- The current command ends: the queued one, else Idle.
  d.Finish = function(self)
    local q = self.queue
    self.queue, self.goto_target, self.attack_target = nil, nil, nil
    self.command, self.cur_imp = q and q[2] or "Idle", q and q[1] or 0
  end
  d.SetActivity = function(self, a) self.current_activity = a end
  d.rfnToggleGarrisoned = function(self, on) self.garrisoned = on end
  d.IsAttackTargetIgnored = function() return false end
  d.IsAggressive = function() return true end
  d.ShouldRespondToAttack = function(self) return not self.attack_target end
  d.RespondToAttack = function(self, t)
    self.responses[#self.responses + 1] = t.handle
    self.command, self.cur_imp, self.attack_target, self.queue = "WaitAttackTarget", 50, t, nil
  end
  return d
end
D = Drone(50, 100000)
UIPlayer.labels.Robots = { D }
Ada = placed(HandleToObject[1], 0)
Bram = placed(HandleToObject[2], 200000)

-- A building from x = -10 m to 10 m (Indoors on), and the engine's sin / cos.
function IsPosOutside(o)
  local x = type(o.GetPos) == "function" and o:GetPos():x() or o:x()
  return not Indoors or x < -10000 or x > 10000
end
function sin(a) return math.floor(4096 * math.sin(math.rad(a / 60)) + 0.5) end
function cos(a) return math.floor(4096 * math.cos(math.rad(a / 60)) + 0.5) end

g_Classes.Skarabei = {}
function Bug(h, x, target)
  local e = placed(make("Skarabei", h, { command = target and "WaitAttackTarget" or "CmdGotoPos", attack_target = target }), x)
  e.CanBeAttacked = function(self) return not self.untouchable end
  table.insert(g_NotificationObjs.AnimalAttack, e)
  return e
end
g_NotificationObjs = { AnimalAttack = {} }
"""


@pytest.fixture
def es(mod):
    rt, AC = mod(SCENE)
    return rt, AC.Escort


def ev(rt, code):
    return rt.eval(code)


def log(rt):
    return list(ev(rt, "D.log").values())


def responses(rt):
    return list(ev(rt, "D.responses").values())


def escort_ada(rt, ES, at=5000):
    rt.execute("Press(D, Ada)")
    rt.execute(f"D.at = {at}")
    ES.tick()


# ---- the menu

def test_menu_offers_escort_then_stop(es):
    rt, ES = es
    assert ev(rt, "Press(D, Ada)") == "Escort " + (ev(rt, "Ada:GetDisplayNameNoStatus()") if
                                                   ev(rt, "Ada.GetDisplayNameNoStatus") else "")
    assert ev(rt, "D.ac_escort == Ada")
    assert ev(rt, "Menu(D, Ada)[1].order_id") == ES.STOP_ORDER
    assert ev(rt, "Menu(D, Bram)[1].order_id") == ES.ORDER
    rt.execute("Press(D, Ada)")
    assert ev(rt, "D.ac_escort") is None


def test_menu_names_the_survivor(es):
    rt, _ = es
    rt.execute("Ada.GetDisplayNameNoStatus = function() return 'Ada 100%' end")
    assert ev(rt, "Menu(D, Ada)[1].text") == "Escort Ada 100%"


def test_drafted_drone_has_no_escort_order(es):
    rt, ES = es
    rt.execute("D.drafted = true")
    assert ev(rt, "#Menu(D, Ada)") == 0
    assert ES.start(ev(rt, "D"), ev(rt, "Ada")) is False


@pytest.mark.parametrize("change", ["D.Invader = true", "D.under_construction = true", "D.player = {}"])
def test_not_offered_for_other_drones(es, change):
    rt, _ = es
    rt.execute(change)
    assert ev(rt, "#Menu(D, Ada)") == 0


def test_not_offered_for_survivors_no_unit_or_non_survivors(es):
    rt, _ = es
    assert ev(rt, "#Menu(Bram, Ada)") == 0
    assert ev(rt, "#Menu(false, Ada)") == 0
    assert ev(rt, "#Menu(D, HandleToObject[4], HandleToObject[3])") == 0
    rt.execute("Ada.dead = true")
    assert ev(rt, "#Menu(D, Ada)") == 0


# ---- following

def test_follows_without_joining_the_survivors_followers(es):
    rt, ES = es
    escort_ada(rt, ES)
    assert log(rt) == ["CmdFollowLeader"]
    assert ev(rt, "D.leader == Ada")
    assert ev(rt, "Ada.followers") is None
    ES.tick()
    assert log(rt) == ["CmdFollowLeader"]  # no re-ordering


def test_docked_drone_leaves_the_station_first(es):
    rt, ES = es
    rt.execute("D.holder = D.robot_station; Press(D, Ada)")
    ES.tick()
    ES.tick()
    assert log(rt) == ["CmdGotoPos"]
    rt.execute("D.holder = nil; D.command = 'Idle'")
    ES.tick()
    assert log(rt) == ["CmdGotoPos", "CmdFollowLeader"]


def test_follow_distance_only_for_escorting_drones(es):
    rt, ES = es
    assert tuple(ev(rt, "{D:GetMinMaxLeaderDist()}").values()) == (1, 2)
    rt.execute("Press(D, Ada)")
    assert tuple(ev(rt, "{D:GetMinMaxLeaderDist()}").values()) == (0, 6000)


def test_panel_shows_who_it_escorts(es):
    rt, ES = es
    rt.execute("Ada.GetDisplayNameNoStatus = function() return 'Ada' end")
    status = "D:GetIPActivityCurrent()"
    assert ev(rt, status) == "Idle"
    rt.execute("Press(D, Ada)")
    assert ev(rt, status) == "Escorting Ada"
    rt.execute("D.current_activity = 'Hunting'")
    assert ev(rt, status) == "Hunting"
    rt.execute("D.current_activity = nil; D.robot_station.working = false")
    assert ev(rt, status) == "Idle"
    rt.execute("D.robot_station.working = true; D.drafted = true")
    assert ev(rt, status) == "Idle"
    rt.execute("D.drafted = false; Press(D, Ada)")
    assert ev(rt, status) == "Idle"


def test_panel_status_is_wrapped_once(es):
    rt, ES = es
    rt.execute("F = g_Classes.CombatQuadcopter.GetIPActivityCurrent")
    ES.install()
    assert ev(rt, "F == g_Classes.CombatQuadcopter.GetIPActivityCurrent")


def test_more_important_commands_are_left_alone(es):
    rt, ES = es
    rt.execute("Press(D, Ada); D.command, D.cur_imp, D.current_activity = 'DoHunt', 40, 'Hunting'")
    ES.tick()
    assert log(rt) == [] and ev(rt, "D.current_activity") == "Hunting"


def test_drafting_the_survivor_keeps_the_escort(es):
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute("Ada.IsManuallyControlled = function() return true end")
    ES.tick()
    assert ev(rt, "D.ac_escort == Ada and D.command") == "CmdFollowLeader"


def test_redirected_to_following_once_out_of_the_station(es):
    # The order to leave has the survivor's old position; don't fly all the way there.
    rt, ES = es
    rt.execute("D.holder = D.robot_station; Press(D, Ada)")
    ES.tick()
    rt.execute("D.holder = nil")
    ES.tick()
    assert log(rt) == ["CmdGotoPos"]  # still leaving
    rt.execute("D.goto_target = D.dest")
    ES.tick()
    assert log(rt) == ["CmdGotoPos", "CmdFollowLeader"]


# ---- survivor indoors

def test_never_idle_between_orders(es):
    rt, ES = es
    rt.execute("D.holder = D.robot_station; Press(D, Ada)")
    ES.tick()
    rt.execute("D.holder = nil; D:Finish()")
    assert ev(rt, "D.command") == "CmdDraftMode" and ev(rt, "D.cur_imp") == 0
    rt.execute("Bug(60, 3000, Ada); D.at = 5000")
    ES.tick()
    assert responses(rt) == [60]
    rt.execute("HandleToObject[60].dead = true; D:Finish()")
    assert ev(rt, "D.command") == "CmdDraftMode"
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader"


def test_waits_where_it_is_when_the_survivor_goes_in(es):
    rt, ES = es
    escort_ada(rt, ES, at=12000)
    rt.execute("Indoors = true")
    for _ in range(3):
        ES.tick()
    assert log(rt) == ["CmdFollowLeader", "CmdDraftMode"]
    rt.execute("Ada.at = 6000")  # another room
    ES.tick()
    assert log(rt) == ["CmdFollowLeader", "CmdDraftMode"]
    rt.execute("Ada.at = 11000")  # out again
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader"


def test_docked_drone_waits_outside_without_looping(es):
    # Reported in game: station next to the house, survivor asleep inside; the drone
    # kept flying between the two.
    rt, ES = es
    rt.execute("Indoors = true; D.holder = D.robot_station; D.at = 20000; Press(D, Ada)")
    ES.tick()
    assert log(rt) == ["CmdGotoPos"]
    x = ev(rt, "D.dest:x()")
    assert 10000 < x <= 40000
    rt.execute("D.holder = nil; D.goto_target = D.dest")
    ES.tick()
    rt.execute("D.at = D.dest:x(); D:Finish()")
    for _ in range(5):
        ES.tick()
    assert log(rt) == ["CmdGotoPos"] and ev(rt, "D.command") == "CmdDraftMode"


def test_drone_stuck_indoors_comes_out(es):
    # A save from the first version: on its way to a stale position inside.
    rt, ES = es
    rt.execute("Press(D, Ada); Indoors = true; D.at = 8000; D.command, D.goto_target = 'CmdGotoPos', {}")
    ES.tick()
    assert log(rt) == ["CmdGotoPos"] and abs(ev(rt, "D.dest:x()")) > 10000


def test_protects_a_survivor_indoors_and_returns_to_its_spot(es):
    rt, ES = es
    rt.execute("Indoors = true")
    escort_ada(rt, ES, at=12000)
    rt.execute("Bug(60, 15000, Ada)")
    ES.tick()
    assert responses(rt) == [60]
    ES.tick()
    rt.execute("HandleToObject[60].dead = true; D.at = 30000; D:Finish()")
    ES.tick()
    assert ev(rt, "D.command") == "CmdGotoPos"


@pytest.mark.parametrize("state", ["hovering", "fighting"])
def test_stop_sends_it_home_when_waiting_or_after_the_fight(es, state):
    rt, ES = es
    rt.execute("Indoors = true")
    if state == "fighting":
        rt.execute("Bug(60, 3000, Ada)")
    escort_ada(rt, ES, at=12000)
    rt.execute("Press(D, Ada)")
    if state == "fighting":
        assert ev(rt, "D.command") == "WaitAttackTarget"
        rt.execute("D:Finish()")
    assert ev(rt, "D.command") == "Idle"


# ---- ending and pausing

@pytest.mark.parametrize("change", ["D.drafted = true", "D.garrisoned = true", "Ada.dead = true",
                                    "Ada.handle = nil"])
def test_escort_ends(es, change):
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute(change)
    ES.tick()
    assert ev(rt, "D.ac_escort") is None and ev(rt, "D.leader") is None
    assert not ES.active()


def test_drafted_drone_gets_no_orders(es):
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute("Bug(60, 3000, Ada); D.drafted = true; D.command, D.cur_imp = 'CmdDraftMode', 50")
    rt.execute("Msg('HumanAttacked', Ada, HandleToObject[60])")
    ES.tick()
    ES.tick()
    assert responses(rt) == [] and ev(rt, "D.command") == "CmdDraftMode"


def test_ordering_a_garrisoned_drone_ungarrisons_it(es):
    rt, ES = es
    rt.execute("D.garrisoned = true")
    escort_ada(rt, ES)
    assert not ev(rt, "D.garrisoned") and ev(rt, "D.command") == "CmdFollowLeader"


@pytest.mark.parametrize("off,on", [
    ("D.awaiting_repair = true", "D.awaiting_repair = nil"),
    ("D.robot_station.working = false", "D.robot_station.working = true"),
])
def test_repair_or_power_loss_pauses(es, off, on):
    rt, ES = es
    rt.execute("Press(D, Ada); D.at = 5000; Bug(60, 3000, Ada);" + off)
    ES.tick()
    rt.execute("Msg('HumanAttacked', Ada, HandleToObject[60])")
    assert log(rt) == [] and responses(rt) == []
    rt.execute(on)
    ES.tick()
    assert responses(rt) == [60]


def test_expedition_pauses(es):
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute("Ada.IsOnExpedition = function(self) return self.away end; Ada.away = true")
    ES.tick()
    ES.tick()
    assert ev(rt, "D.command") == "Idle" and ev(rt, "D.ac_escort == Ada")
    rt.execute("Ada.away = false")
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader"


# ---- fighting

def test_attacks_what_comes_at_the_survivor_first(es):
    rt, ES = es
    rt.execute("Bug(60, 4000); Bug(61, 30000, Ada)")
    escort_ada(rt, ES)
    assert responses(rt) == [61]


def test_attacks_active_threats_within_guard_range_only(es):
    rt, ES = es
    rt.execute("Bug(60, 61000); Bug(61, 62000, Ada); Bug(62, 5000).command = 'CmdEat'")
    escort_ada(rt, ES)
    assert responses(rt) == []
    rt.execute("HandleToObject[60].at = 59000")
    ES.tick()
    assert responses(rt) == [60]


def test_skips_enemies_it_cannot_attack(es):
    rt, ES = es
    rt.execute("Bug(60, 2000, Ada).untouchable = true; Bug(61, 9000, Ada)")
    escort_ada(rt, ES)
    assert responses(rt) == [61]


def test_follows_again_after_the_fight(es):
    rt, ES = es
    rt.execute("Bug(60, 3000, Ada)")
    escort_ada(rt, ES)
    rt.execute("HandleToObject[60].dead = true; D.command, D.cur_imp, D.attack_target = 'Idle', 0, nil")
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader"


def test_responds_at_once_when_the_survivor_is_hit(es):
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute("Bug(60, 3000); Msg('HumanAttacked', Bram, HandleToObject[60])")
    assert responses(rt) == []
    rt.execute("Msg('HumanAttacked', Ada, HandleToObject[60])")
    assert responses(rt) == [60]


def test_breaks_off_beyond_the_leash_and_waits_before_the_next_attack(es):
    rt, ES = es
    rt.execute("Bug(60, 3000, Ada)")
    escort_ada(rt, ES)
    rt.execute("D.at = 79000; Clock = 20000")
    ES.tick()
    assert ev(rt, "D.command") == "WaitAttackTarget"
    rt.execute("D.at = 81000")
    ES.tick()
    assert ev(rt, "D.command") == "CmdDraftMode"
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader" and responses(rt) == [60]
    rt.execute("Clock = 23000")
    ES.tick()
    assert responses(rt) == [60]  # still too far away
    rt.execute("D.at = 60000")
    ES.tick()
    assert responses(rt) == [60, 60]
    rt.execute("D.at = 81000")  # again, without having been back at their side
    ES.tick()
    assert ev(rt, "D.command") == "CmdDraftMode"


def switch_scene(rt, ES, first):
    """D is fighting bug 60; the next order is allowed."""
    rt.execute(first)
    escort_ada(rt, ES)
    assert responses(rt) == [60]
    # As in the game: no switching while its target fights back.
    rt.execute("D.ShouldRespondToAttack = function() return false end; Clock = Clock + 1000")


def test_switches_to_what_attacks_the_survivor(es):
    # Reported in game: it stayed on a Juno while the survivor was far away.
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 10000)")
    rt.execute("Bug(61, 30000, Ada)")
    ES.tick()
    ES.tick()
    assert responses(rt) == [60, 61]
    assert ev(rt, "D.queue[2]") == "CmdDraftMode"


def test_switches_only_to_a_clearly_closer_hostile(es):
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 20000)")
    rt.execute("Bug(61, 16000)")
    ES.tick()
    assert responses(rt) == [60]
    rt.execute("HandleToObject[61].at = 15000")
    ES.tick()
    assert responses(rt) == [60, 61]


def test_stays_on_the_attacker_when_another_is_closer(es):
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 30000, Ada)")
    rt.execute("Bug(61, 3000)")
    ES.tick()
    assert responses(rt) == [60]


def test_swarm_does_not_make_it_flip_flop(es):
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 4000, Ada)")
    rt.execute("for i = 61, 66 do Bug(i, 4000, Ada) end")
    for i in range(20):
        rt.execute(f"for j = 60, 66 do HandleToObject[j].at = 1000 + (j * 7 + {i} * 13) % 40 * 100 end")
        rt.execute("Clock = Clock + 1000")
        ES.tick()
        rt.execute("Msg('HumanAttacked', Ada, HandleToObject[63])")
    assert responses(rt) == [60]


def test_hit_while_the_drone_fights_something_else(es):
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 10000)")
    rt.execute("Bug(61, 12000); Msg('HumanAttacked', Ada, HandleToObject[61])")
    assert responses(rt) == [60, 61]


SPARE = ["B.forced_pacification = true", "B.is_tamed = true",
         "B.attack_target = nil; B.GetTamingActivityObject = function() return {} end"]


@pytest.mark.parametrize("spare", SPARE)
def test_breaks_off_when_its_target_is_pacified_or_to_be_tamed(es, spare):
    # Reported in game: it went on attacking a pacified Broodmother marked for taming.
    rt, ES = es
    switch_scene(rt, ES, "B = Bug(60, 10000, Ada)")
    rt.execute(spare)
    ES.tick()
    ES.tick()
    assert ev(rt, "D.command") == "CmdFollowLeader" and responses(rt) == [60]
    rt.execute("Clock = Clock + 5000; Msg('HumanAttacked', Bram, B)")
    ES.tick()
    assert responses(rt) == [60]


def test_a_fight_the_game_started_does_not_end_idle(es):
    # Idle, the game's scheduler gives it a Combat job, which picked the pacified bug again.
    rt, ES = es
    escort_ada(rt, ES)
    rt.execute("B = Bug(60, 10000); D.command, D.cur_imp, D.attack_target = 'CmdActivityFunc', 0, B;"
               "D.current_activity = 'Combat'; Clock = Clock + 1000")
    ES.tick()
    assert ev(rt, "D.queue[2]") == "CmdDraftMode"
    rt.execute("B.forced_pacification = true")
    ES.tick()
    assert ev(rt, "D.command") == "CmdDraftMode" and not ev(rt, "D.current_activity")


def test_the_games_search_skips_pacified_creatures(es):
    rt, _ = es
    rt.execute("B = Bug(60, 5000)")
    search = "g_Classes.CombatQuadcopter.IsAttackTarget(D, B)"
    assert ev(rt, search)
    rt.execute("B.forced_pacification = true")
    assert not ev(rt, search)
    rt.execute("D.Invader = true")  # not for enemy drones
    assert ev(rt, search)


def test_turns_to_another_hostile_when_its_target_is_pacified(es):
    rt, ES = es
    switch_scene(rt, ES, "B = Bug(60, 5000, Ada)")
    rt.execute("B.forced_pacification = true; Bug(61, 30000)")
    ES.tick()
    assert responses(rt) == [60, 61]


def test_fights_a_creature_marked_for_taming_that_attacks(es):
    rt, ES = es
    rt.execute("Bug(60, 5000, Ada).GetTamingActivityObject = function() return {} end")
    escort_ada(rt, ES)
    assert responses(rt) == [60]


def test_no_feature_sees_a_pacified_creature_as_an_enemy(mod):
    rt, AC = mod(SCENE)
    rt.execute("Bug(60, 5000, Ada).forced_pacification = true; Bug(61, 6000)")
    assert len(AC.Util.enemies()) == 1


def test_shooting_an_obstruction_is_not_a_target_change(es):
    rt, ES = es
    switch_scene(rt, ES, "Bug(60, 10000)")
    rt.execute("D.attack_target = Bug(61, 30000); D.attack_obstruction = D.attack_target")
    ES.tick()
    assert responses(rt) == [60]


def test_can_defend_itself_on_the_way_there(es):
    rt, ES = es
    rt.execute("Press(D, Ada); D:RespondToAttack(Bug(60, 99000, D))")
    ES.tick()
    assert ev(rt, "D.command") == "WaitAttackTarget"


def test_protects_a_survivor_in_a_mech(es):
    rt, ES = es
    rt.execute("Mech = { handle = 70, GetPos = function() return point(0, 0, 0) end }; Ada.operated_mech = Mech")
    escort_ada(rt, ES)
    assert ev(rt, "D.leader == Mech")
    rt.execute("Bug(60, 30000, Mech)")
    ES.tick()
    assert responses(rt) == [60]


# ---- install

def test_reload_keeps_one_handler_and_one_order(es):
    from conftest import MOD
    rt, ES = es
    ES.install()
    assert ev(rt, "Placed") == 2
    run = rt.eval("function(code, env) return assert(load(code, 'x', 't', env))() end")
    env = rt.eval("MakeModEnv()")
    for f in ("AdvancedCombat", "Escort"):
        run((MOD / "Code" / f"{f}.lua").read_text(encoding="utf-8"), env)
    assert ev(rt, "Placed") == 2
    assert ev(rt, "HandlerCount('GenerateDirectOrders')") == 1
    rt.execute("Press(D, Ada)")
    assert ev(rt, "D.ac_escort == Ada")
    assert ev(rt, "select(2, D:GetMinMaxLeaderDist())") == 6000


def test_works_without_the_robots_dlc(mod):
    _, AC = mod("")
    assert AC.Escort.install() is False
    assert AC.Escort.active() is False
