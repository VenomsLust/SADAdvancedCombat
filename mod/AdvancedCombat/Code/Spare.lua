-- Advanced Combat / Spare: survivors, the mechs they pilot and battle drones leave a creature alone once it is
-- pacified, tamed or marked for taming (U.spared). No toggle.
--
-- The game only keeps pacifying weapons off a pacified creature (UnitAnimal:
-- CanBeTargeted); everyone else fights on until it's dead. Two parts:
--   * the game's own target search (FindAttackTarget: drafted and idle, a drone's Combat
--     job, turrets) skips it: IsAttackTarget, which only that search asks, says no;
--   * a survivor, mech or drone already on it is told to ignore it for a while (UnitCombat:
--     SetAttackTargetIgnored): AttackTargetStep then ends the attack the normal way.
--
-- The player can still have it killed: an order given once it's already spared goes
-- through. Orders carry COMBAT_KEEP_TARGET (attack_keep_target), the game's own choices
-- don't, and a new attack clears the ignore (SetAttackTarget). Hunting and the like run
-- in other commands and are left alone. Turrets use Human.IsAttackTarget, and a mech asks
-- its pilot's (CombatMechBase:IsAttackTarget).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local SP = AC.Spare or {}

SP.Version = "1.2.0"

SP.Config = SP.Config or {
	ignore_ms = 5000, -- how long to ignore it (game ms); renewed while the game picks it again
}

SP.Limits = { ignore_ms = { 1000, 60000 } }

SP.state = SP.state or {}
SP.state.hostile = SP.state.hostile or U.weak() -- unit -> the target they had before it was spared
SP.state.stopped = SP.state.stopped or 0

local ATTACKS = { WaitAttackTarget = true, CmdAttackMove = true }

local function attacking(u)
	return ATTACKS[U.field(u, "command") or ""] or U.field(u, "current_activity") == "Combat"
end

local function units()
	local out = {}
	for _, s in ipairs(U.survivors()) do
		out[#out + 1] = s
		if U.valid(s) and U.in_mech(s) then out[#out + 1] = U.field(s, "operated_mech") end
	end
	local ES = AC.Escort
	for _, d in ipairs(ES and ES.drones() or {}) do
		if ES.is_drone(d) then out[#out + 1] = d end
	end
	return out
end

-- One pass. Returns how many units were told to stop.
function SP.tick()
	local hostile = SP.state.hostile
	local n = 0
	for _, s in ipairs(units()) do
		local t = U.valid(s) and attacking(s) and U.field(s, "attack_target")
		if not t or not U.valid(t) then
			hostile[s] = nil
		elseif not U.spared(t) then
			hostile[s] = t
		elseif (hostile[s] == t or not U.field(s, "attack_keep_target"))
			and not U.call(s, "IsAttackTargetIgnored", t) then
			U.call(s, "SetAttackTargetIgnored", t, SP.Config.ignore_ms)
			hostile[s] = nil
			SP.state.stopped = SP.state.stopped + 1
			n = n + 1
		end
	end
	return n
end

function SP.stats()
	return { stopped = SP.state.stopped }
end

-- Wraps IsAttackTarget of a class once (marked on the class, as in RangedOnly.patch).
local function patch(class)
	local m = rawget(class, "AdvancedCombat_Spare")
	if type(m) ~= "table" then
		local original = class.IsAttackTarget
		if type(original) ~= "function" then return false end
		m = { original = original }
		class.AdvancedCombat_Spare = m
		class.IsAttackTarget = function(self, target, ...)
			if not self.Invader and m.spared(target) then return end
			return m.original(self, target, ...)
		end
	end
	m.spared = U.spared
	return true
end

function SP.install()
	local classes = U.global("g_Classes")
	if type(classes) ~= "table" or type(classes.Human) ~= "table" then return false end
	local ok = patch(classes.Human)
	-- Not there without the Robots DLC.
	if type(classes.CombatQuadcopter) == "table" then ok = patch(classes.CombatQuadcopter) and ok end
	return ok
end

AC.register("Spare", SP)
