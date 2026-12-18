"""Help fight back attackers: undrafted survivors with the game's Fight back attackers on
join a fight near them (an enemy coming at a survivor, or a survivor hit) through the
game's RespondToAttack, and keep fighting while active threats are in range."""

import pytest

SCENE = r"""
g_Classes.Human.UnitRestrictions = { { id = "allow_counter_strike", rollover_text = "Counter attack." } }
-- The game's OnMsg / Msg (CommonLua/Core/cthreads.lua).
local handlers = {}
OnMsg = setmetatable({}, { __newindex = function(_, msg, fn)
  handlers[msg] = handlers[msg] or {}
  table.insert(handlers[msg], fn)
end })
function Msg(msg, ...) for _, fn in ipairs(handlers[msg] or {}) do fn(...) end end
function HandlerCount(msg) return #(handlers[msg] or {}) end

g_Classes.Skarabei = {}
local function enemy(handle, x, cmd)
  local e = make("Skarabei", handle, { Name = "Bug", command = cmd, at = x })
  e.IsDead = function(self) return self.dead end
  e.GetPos = function(self) return point(self.at, 0, 0) end
  e.CanBeAttacked = function(self, by) return not self.untouchable end
  return e
end
Bug = enemy(20, 40000, "Idle")      -- 30 m from the helper
Other = enemy(21, 15000, "Idle")    -- 5 m from the helper
g_NotificationObjs = { AnimalAttack = { Bug, Other } }

Victim = HandleToObject[1]
Victim.GetPos = function(self) return point(0, 0, 0) end
Helper = HandleToObject[2]
Helper.at = 10000
Helper.GetPos = function(self) return point(self.at, 0, 0) end
Helper.range = 25000  -- a short bow
Helper.GetAttackRange = function(self) return self.range end
Helper.can_attack = true
Helper.allow_counter_strike = true
Helper.IsManuallyControlled = function(self) return self.drafted end
Helper.IsAttackTargetIgnored = function(self, t) return self.ignores end
Helper.IsAggressive = function(self, why) return self.allow_counter_strike and not self.direct_order end
Helper.ShouldRespondToAttack = function(self, t) return not self.busy end
Responses = {}
Helper.RespondToAttack = function(self, t, enrage, distress)
  Responses[#Responses + 1] = { t.handle, enrage, distress }
end
Clock = 10000
function GameTime() return Clock end
"""


@pytest.fixture
def hf(mod):
    rt, AC = mod(SCENE)
    return rt, AC.HelpFightBack


def responses(rt):
    return [list(r.values()) for r in rt.globals().Responses.values()]


def targets(rt):
    return [r[0] for r in responses(rt)]


def attack(rt):
    rt.execute("Msg('HumanAttacked', Victim, Bug)")
    return len(responses(rt))


def test_has_no_toggle_of_its_own_and_rewrites_fight_back_rollover(hf):
    rt, HF = hf
    assert HF.install()
    entries = list(rt.globals().g_Classes.Human.UnitRestrictions.values())
    assert "ac_help_fight_back" not in [r.id for r in entries]
    fb = entries[0]
    assert fb.id == "allow_counter_strike"
    assert "keep fighting while threats are near" in fb.rollover_text
    assert fb.ac_original_rollover_text == "Counter attack."
    HF.install()  # idempotent: the original text is kept
    assert fb.ac_original_rollover_text == "Counter attack."


def test_hooks_human_attacked_once_across_reloads(mod):
    from conftest import MOD, code_files
    rt, AC = mod(SCENE)
    g = rt.globals()
    assert g.HandlerCount("HumanAttacked") == 2  # this feature's and Escort's
    AC.HelpFightBack.install()
    assert g.HandlerCount("HumanAttacked") == 2
    # A mod reload: every code file again, in a fresh mod environment.
    env = rt.eval("MakeModEnv()")
    run = rt.eval("function(code, env, name) return assert(load(code, name, 't', env))() end")
    for f in code_files():
        run((MOD / f).read_text(encoding="utf-8"), env, f)
    assert g.HandlerCount("HumanAttacked") == 2
    # The one handler calls the reloaded code: one response per attack, counted there.
    assert attack(rt) == 1
    assert env.AdvancedCombat.HelpFightBack.stats().responses == 1
    assert AC.HelpFightBack.stats().responses == 0


# ---------------------------------------------------------------- a survivor is hit

def test_helps_when_a_survivor_nearby_is_hit(hf):
    rt, HF = hf
    assert attack(rt) == 1
    assert responses(rt) == [[20, 0, True]]  # RespondToAttack(attacker, 0, distress_call)
    assert HF.stats().responses == 1


def test_needs_fight_back_attackers(hf):
    rt, HF = hf
    ex = rt.execute
    ex("Helper.allow_counter_strike = false")
    assert attack(rt) == 0
    ex("Helper.allow_counter_strike = true; Helper.direct_order = true")
    assert attack(rt) == 0  # the game doesn't count them as aggressive
    ex("Helper.direct_order = false")
    assert attack(rt) == 1


@pytest.mark.parametrize("setup", [
    "Helper.drafted = true",
    "Helper.operated_mech = {}",
    "Helper.fleeing = true",
    "Helper.can_attack = false",
    "Helper.ignores = true",
    "Bug.untouchable = true",
    "Helper.busy = true",                    # the game's ShouldRespondToAttack says no
    "Helper.attack_target = Other",          # already fighting
    "Helper.attack_target_scheduled = Bug",
    "Helper.command = 'WaitAttackTarget'",   # between swings
])
def test_skips(hf, setup):
    rt, HF = hf
    rt.execute(setup)
    assert attack(rt) == 0


def test_the_victim_is_not_their_own_helper(hf):
    rt, HF = hf
    assert HF.on_attacked(rt.globals().Helper, rt.globals().Bug) == 0


def test_range(hf):
    rt, HF = hf
    g, ex = rt.globals(), rt.execute
    assert HF.radius(g.Helper) == 25000  # bow, Hunt Threats off: weapon range
    ex("Helper.at = 30000")
    assert attack(rt) == 0  # 30 m > 25 m
    ex("Helper.ac_hunt_threats = true")
    assert HF.radius(g.Helper) == 50000  # Hunt Threats radius: 2 x 25 m
    assert attack(rt) == 1
    ex("Helper.ac_hunt_threats = false; Helper.range = 1500; Helper.at = 19000")
    assert HF.radius(g.Helper) == 20000  # knife: the 20 m floor
    assert attack(rt) == 2
    ex("Helper.at = 21000")
    assert attack(rt) == 2


def test_errors_never_escape_the_handler(hf):
    rt, HF = hf
    rt.execute("Helper.RespondToAttack = function() error('boom') end")
    attack(rt)  # U.call pcalls; the handler pcalls too


# ---------------------------------------------------------------- an enemy approaches

def test_responds_to_an_enemy_coming_at_a_survivor_before_it_bites(hf):
    rt, HF = hf
    ex = rt.execute
    assert HF.tick() == 0  # nobody is being gone for; idle bugs are left alone
    ex("Bug.command = 'WaitAttackTarget'; Bug.attack_target = Victim; Bug.at = 60000; Helper.at = -30000")
    assert HF.tick() == 0  # the victim is 30 m away: out of a bow's 25 m
    ex("Helper.at = 10000")
    assert HF.tick() == 1 and targets(rt) == [20]  # 10 m away: goes for the bug, 50 m off


def test_responds_to_an_enemy_coming_at_the_helper_themself(hf):
    rt, HF = hf
    rt.execute("Bug.command = 'WaitAttackTarget'; Bug.attack_target = Helper")
    assert HF.tick() == 1 and targets(rt) == [20]


def test_only_attacks_on_survivors_count(hf):
    rt, HF = hf
    rt.execute("Pet = make('Skarabei', 30, {}); Bug.command = 'WaitAttackTarget'; Bug.attack_target = Pet")
    assert HF.tick() == 0


def test_one_order_per_retry_ms(hf):
    rt, HF = hf
    ex = rt.execute
    ex("Bug.command = 'WaitAttackTarget'; Bug.attack_target = Victim")
    assert HF.tick() == 1
    assert HF.tick() == 0  # same game time
    ex("Clock = Clock + 1000")
    assert HF.tick() == 1


# ---------------------------------------------------------------- keep fighting

def test_keeps_fighting_while_threats_are_in_range(hf):
    rt, HF = hf
    ex = rt.execute
    ex("Other.command = 'CmdForcedApproach'")  # an active bug 5 m away, going for nobody yet
    assert HF.tick() == 0  # not in a fight: left to work
    ex("Helper.attack_target = Bug")
    assert HF.tick() == 0  # fighting: now engaged
    ex("Bug.dead = true; Helper.attack_target = nil; Clock = 20000")
    assert HF.tick() == 1 and targets(rt) == [21]  # out of targets: the next threat in range
    ex("Other.dead = true; Clock = 30000")
    assert HF.tick() == 0  # nothing left: back to work
    assert not HF.state.engaged[rt.globals().Helper]


def test_keep_fighting_ignores_idle_and_distant_threats(hf):
    rt, HF = hf
    ex = rt.execute
    ex("Helper.attack_target = Bug")
    HF.tick()
    ex("Bug.dead = true; Helper.attack_target = nil; Clock = 20000")
    assert HF.tick() == 0  # Other is grazing (Idle)
    ex("Other.command = 'CmdForcedApproach'; Other.at = 90000; Clock = 30000")
    assert HF.tick() == 0  # active, but 80 m away
    assert not HF.state.engaged[rt.globals().Helper]
    ex("Other.at = 15000; Clock = 40000")
    assert HF.tick() == 0  # back in range, but the fight was over for them


def test_a_hit_engages_the_helper_too(hf):
    rt, HF = hf
    ex = rt.execute
    assert attack(rt) == 1  # sent after Bug
    ex("Bug.dead = true; Other.command = 'CmdForcedApproach'; Clock = 20000")
    assert HF.tick() == 1 and targets(rt) == [20, 21]
