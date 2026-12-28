"""Mech Gunner: a drafted mech on a move order fires its machine gun on the way."""

import pytest

SCENE = r"""
Clock = 10000
function GameTime() return Clock end
function IsValidThread(t) return type(t) == "table" and t.alive == true end
function DeleteThread(t) t.alive = false end
Threads = {}
function CreateGameTimeThread(fn, ...)
  local t = { alive = true, fn = fn, args = { ... } }
  Threads[#Threads + 1] = t
  return t
end
abs = function(a) return a < 0 and -a or a end
function AngleDiff(a, b) return (a - b + 10800) % 21600 - 10800 end
function CalcOrientation(m, t) return t.bearing end
const = {}
for i, n in ipairs{ "nspLos", "nspLimitRange", "nspLimitPitch", "nspGetDist", "nspCylinder",
  "nspDefaultTargetZ", "nspCollisionRadius", "nspSrcGet" } do const[n] = 1 << i end
function NearestSpotPos(m, t, aim, spot, flags, range)
  if t.hidden or t.dist > range then return end
  return t.dist, 0, 0, 1, 2, 0, 0, 0, t.dist, t.dist
end
function ApplyTargetVisibility(hit, t, pos, visible, all) return hit * visible // all, 50, 100 end
function GetFutureTargetPos(t, pos) return pos end
FX = {}
function PlayFX(...) FX[#FX + 1] = table.concat({ (...), (select(2, ...)) }, ":") end
Resources = { Gun = { id = "Gun", AttackType = "ranged" } }

function Bug(h, bearing, dist)
  local b = make("Skarabei", h, { bearing = bearing * 60, dist = dist * 1000, combat_mobile = true,
    GetDefaultTargetZ = function() return 1000 end, CanBeAttacked = function() return true end,
    IsAffectedByWeapon = function() return true end, IsDead = function(self) return self.dead end,
    AvoidAttackModify = function(self, hit) return hit - 10 end })
  b.GetPos = function(self) return point(self.dist, 0, 0) end -- make() sets its own
  return b
end
local mech = {
  IsManuallyControlled = function() return true end, IsAttackSearchActive = function() return true end,
  GetAttackWeapons = function() return "Gun" end, GetAttackRange = function() return 50000, 500 end,
  GetPos = function() return point(0, 0, 0) end, GetAngle = function() return 0 end,
  GetMaxCollisionRadius = function() return 0 end, CanDetect = function() return true end,
  FindAttackTarget = function(self) return Best end,
  GetNearbyAttackTargets = function(self) return Near end,
  EquipWeapon = function(self) return self.arm end, GetNextAttackTime = function(self) return self.next or 0 end,
  GetWeaponHitChance = function() return 80 end, ModifyHitChance = function(self, hit) return hit end,
  TimeToAttackMoment = function() return 0 end, AimAttack = function(self) self.aimed = (self.aimed or 0) + 1 end,
  WaitPerformAttack = function() end, RestoreWeapon = function(self) self.restored = true end,
  FaceAttackTarget = function(self, t) self.faced = t; return 50, self.off or 0 end,
}
mech.__index = mech
function Mech(class, h, extra)
  g_Classes[class] = setmetatable(extra or {}, mech)
  g_Classes[class].__index = g_Classes[class]
  local m = make(class, h, { command = "CmdGotoPos", can_attack = true, arm = { "arm" } })
  m.GetPos = mech.GetPos
  Ada.operated_mech = m
  return m
end
Ada = HandleToObject[1]
g_Classes.Skarabei = {}
B = Bug(60, 0, 20)
Best, Near = B, { B }
"""

HEAVY = SCENE + r"""
M = Mech("CombatMech", 50, { SetTorsoFace = function(self, p) self.torso_to = p; return 7 end })
"""

LIGHT = SCENE + r"""
M = Mech("SmallMech", 51, {
  weapon_face_fov = 120 * 60, muzzle_rotate_rpm = 300,
  TryOrientWeapon = function(self, t) self.faced = t; return 50, 0 end,
  ResetWeaponOrientation = function(self) self.reset = true end, MuzzleRotationProc = function() end })
Barrel = 0
M.gun = make("Gun", 52, { GetVisualAngleLocal = function() return Barrel end,
  SetAngle = function(self, a) Barrel = a end })
"""


@pytest.fixture
def heavy(mod):
    rt, AC = mod(HEAVY)
    return rt, AC.MechGunner


@pytest.fixture
def light(mod):
    rt, AC = mod(LIGHT)
    return rt, AC.MechGunner


def step(rt, MG, ms=50):
    rt.execute(f"Clock = Clock + {ms}")
    n = MG.step()
    assert MG.state.error is None
    return n


def test_fires_while_walking(heavy):
    rt, MG = heavy
    assert step(rt, MG) == 1
    assert rt.eval("M.faced == B and #Threads") == 1
    # the game's own method and objects only: this thread is saved with the game
    assert rt.eval("Threads[1].fn == M.WaitPerformAttack and Threads[1].args[1] == M and Threads[1].args[4] == B")
    # 80% * half visible - 10 for the target's avoidance
    assert rt.eval("Threads[1].args[6]") == 30 and rt.eval("Threads[1].args[10]") == 10
    assert rt.eval("M.command") == "CmdGotoPos" and rt.eval("M.attack_target") is None


def test_one_shot_at_a_time_and_at_the_guns_rate(heavy):
    rt, MG = heavy
    step(rt, MG)
    step(rt, MG)
    assert rt.eval("#Threads") == 1
    rt.execute("Threads[1].alive = false; M.next = Clock + 300")
    step(rt, MG)
    assert rt.eval("#Threads") == 1 and rt.eval("M.aimed") == 1
    step(rt, MG, 300)
    assert rt.eval("#Threads") == 2


def test_waits_until_the_gun_points_at_it(heavy):
    rt, MG = heavy
    rt.execute("M.off = 20 * 60")
    step(rt, MG)
    assert rt.eval("M.faced == B and #Threads") == 0


@pytest.mark.parametrize("why", [
    "M.command = 'CmdPrepareBarrage'", "M.command = 'CmdLeap'", "M.command = 'CmdDraftMode'",
    "M.command = 'WaitAttackTarget'", "M.command = 'CmdAttackMove'", "M.leaping_to = {}", "M.siege_mode = true",
    "M.siege_transition = { alive = true }", "M.can_attack = false", "M.dismounting = {}",
    "M.IsManuallyControlled = function() return false end"])
def test_only_on_a_move_order(heavy, why):
    rt, MG = heavy
    rt.execute(why)
    assert step(rt, MG) == 0 and rt.eval("#Threads") == 0


@pytest.mark.parametrize("why", [
    "B.dead = true", "B.hidden = true", "B.dist = 60000", "B.forced_pacification = true"])
def test_holds_fire(heavy, why):
    rt, MG = heavy
    rt.execute(why)
    step(rt, MG)
    assert rt.eval("#Threads") == 0


def test_moves_on_to_the_next_target(heavy):
    rt, MG = heavy
    step(rt, MG)
    rt.execute("Threads[1].alive = false; B.dead = true; C = Bug(61, 90, 30); Best = C")
    step(rt, MG, 250)
    assert rt.eval("M.faced == C and Threads[2].args[4] == C")


def test_the_torso_follows_the_path_only_without_a_target(heavy):
    rt, MG = heavy
    MG.install()  # wrapped once
    assert rt.eval("M:SetTorsoFace('path')") == 7
    step(rt, MG)
    assert rt.eval("M:SetTorsoFace('path 2')") is None and rt.eval("M.torso_to") == "path"
    rt.execute("M.command = 'CmdPrepareBarrage'")
    assert rt.eval("M:SetTorsoFace('barrage')") == 7


def test_stops_when_the_move_ends(heavy):
    rt, MG = heavy
    step(rt, MG)
    rt.execute("M.command = 'CmdDraftMode'")
    assert step(rt, MG) == 0
    assert rt.eval("not Threads[1].alive and M.restored") and MG.state.guns[rt.eval("M")] is None


def test_leaves_the_gun_to_an_attack_that_takes_over(heavy):
    rt, MG = heavy
    step(rt, MG)
    rt.execute("M.command = 'WaitAttackTarget'")
    step(rt, MG)
    assert rt.eval("not Threads[1].alive and M.restored == nil")


def test_a_last_shot_finishes_before_the_gun_rests(heavy):
    rt, MG = heavy
    step(rt, MG)
    rt.execute("B.dead = true; Best, Near = nil, {}")
    step(rt, MG, 250)
    assert rt.eval("Threads[1].alive and M.restored == nil")
    rt.execute("Threads[1].alive = false")
    step(rt, MG)
    assert rt.eval("M.restored")


def test_paused_or_turned_off(heavy):
    rt, MG = heavy
    step(rt, MG)
    rt.execute("Threads[1].alive = false")
    step(rt, MG, 0)
    assert rt.eval("#Threads") == 1
    MG.Config.enabled = False
    assert step(rt, MG) == 0


def test_light_mech_skips_what_is_behind_it(light):
    rt, MG = light
    rt.execute("B.bearing = 180 * 60; C = Bug(61, 50, 24); D = Bug(62, -40, 22); Near = { B, C, D }")
    step(rt, MG)
    assert rt.eval("M.faced == D and Threads[1].args[4] == D")


def test_light_mech_barrels(light):
    rt, MG = light
    step(rt, MG)
    step(rt, MG)
    assert rt.eval("Barrel") == 2 * 90 * 60 and rt.eval("#FX") == 1
    rt.execute("M.command = 'CmdDraftMode'")
    step(rt, MG)
    assert rt.eval("#FX") == 2 and rt.eval("M.reset")
    assert rt.eval("M.muzzle_rotation_thread.fn == M.MuzzleRotationProc")
