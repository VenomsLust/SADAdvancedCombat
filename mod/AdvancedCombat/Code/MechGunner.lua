-- Advanced Combat / Mech Gunner: a drafted mech on a move order fires its machine gun
-- on the way, like a tank. No toggle. Leap and Barrage are the player's, untouched.
--
-- The game only shoots from its attack command (WaitAttackTarget), which stops the mech
-- first (AttackTargetStep, StopCombatMove). But aiming only turns the parts on top, and
-- the shot doesn't use the legs' animation, so both work while CmdGotoPos walks:
--   * combat mech: FaceAttackTarget turns the torso and arms (all around), and the attack
--     animation plays on the gun arm;
--   * light mech: TryOrientWeapon turns the gun, up to weapon_face_fov / 2 (60 degrees) to
--     either side. Its body is its legs, so it can't shoot at what's behind it.
-- Target choice, line of fire, hit chance, cooldown and damage are the game's own
-- (FindAttackTarget, NearestSpotPos, ..., WaitPerformAttack), as in AttackTargetStep.
--
-- attack_target is never set: it would put the mech in combat state and change its path
-- class mid-walk. So the light mech's barrels, which spin while it is set, are spun here.
--
-- While walking, the game turns the torso to the path at each step (OnGotoStep ->
-- SetTorsoFace). That is wrapped to do nothing while we aim.
--
-- Threads: the aiming loop is a real-time thread (not saved with the game), which runs
-- only while a mech is walking. Each shot is a game-time thread, which is saved, so it
-- runs a method of the game with the game's objects only, never this mod's code.

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local MG = AC.MechGunner or {}

MG.Version = "1.0.0"
MG.game_time = true -- notice a mech setting off as fast at any game speed

MG.Config = MG.Config or {
	enabled = true,
	aim_ms = 50,        -- real ms between two aim updates
	aim_deg = 6,        -- fire when the gun is within this many degrees of the target
	retarget_ms = 2000, -- look for a better target this often (game ms)
	search_ms = 250,    -- without a target, or a shot at it, look for one this often (game ms)
}

MG.Limits = { aim_ms = { 33, 250 }, aim_deg = { 1, 45 }, retarget_ms = { 250, 30000 }, search_ms = { 100, 5000 } }

MG.state = MG.state or {}
MG.state.guns = MG.state.guns or U.weak() -- mech -> { target, search_at, retarget_at, shot, time, spinning, raised }
MG.state.shots = MG.state.shots or 0

local function valid_thread(t)
	local fn = U.global("IsValidThread")
	return t and type(fn) == "function" and fn(t) and true or false
end

-- The mech s pilots, if it's walking on a move order and may shoot. (Barrage, Leap,
-- attack orders and attack-move are other commands.)
function MG.walking_mech(s)
	local m = U.valid(s) and U.field(s, "operated_mech")
	if not m or not U.valid(m) or U.field(m, "command") ~= "CmdGotoPos" then return end
	if not U.call(m, "IsManuallyControlled") or not U.field(m, "can_attack") then return end
	if U.field(m, "siege_mode") or valid_thread(U.field(m, "siege_transition"))
		or U.field(m, "leaping_to") or U.field(m, "dismounting") or U.field(s, "dismounting") then return end
	return m
end

function MG.walking()
	local out = {}
	if not MG.Config.enabled then return out end
	for _, s in ipairs(U.survivors()) do
		local m = MG.walking_mech(s)
		if m then out[#out + 1] = m end
	end
	return out
end

-- Can the gun turn to t? Only the light mech's is limited.
local function in_arc(m, t)
	local fov = U.field(m, "weapon_face_fov")
	if type(m.TryOrientWeapon) ~= "function" or type(fov) ~= "number" then return true end
	return abs(AngleDiff(CalcOrientation(m, t), m:GetAngle())) <= fov // 2
end

-- Where to hit t from here: the point, visible and total target spots, and distance; nil
-- without a line of fire in range. The same query as AttackTargetStep's.
local function line_of_fire(m, t, range)
	local c = const
	local flags = c.nspLos | c.nspLimitRange | c.nspLimitPitch | c.nspGetDist | c.nspCylinder
		| c.nspDefaultTargetZ | c.nspCollisionRadius | c.nspSrcGet
	local x, y, z, visible, all, _, _, _, dist = NearestSpotPos(m, t, m.aim_spot, t.target_spot, flags,
		range, 0, t:GetDefaultTargetZ(), m:GetMaxCollisionRadius(range), m.attack_pitch_max, m.attack_pitch_min)
	if x then return point(x, y, z), visible, all, dist end
end

local function can_shoot(m, t, weapon)
	return U.valid(t) and not U.call(t, "IsDead") and not U.spared(t)
		and t:CanBeAttacked(m) and t:IsAffectedByWeapon(weapon) and in_arc(m, t)
end

-- The game's choice of target, or when the gun can't turn to that one, the closest it can.
function MG.pick(m, weapon, range)
	local t = m:FindAttackTarget(range)
	if t and can_shoot(m, t, weapon) and line_of_fire(m, t, range) then return t end
	if not m:IsAttackSearchActive() then return end
	local pos, near = U.pos_of(m), {}
	for _, o in ipairs(m:GetNearbyAttackTargets(range) or {}) do
		if o ~= t and can_shoot(m, o, weapon) then
			near[#near + 1] = { obj = o, d = U.dist(pos, U.pos_of(o)) or range }
		end
	end
	table.sort(near, function(a, b) return a.d < b.d end)
	for i = 1, #near < 8 and #near or 8 do -- line of fire checks aren't free
		local o = near[i].obj
		if m:CanDetect(o) and line_of_fire(m, o, range) then return o end
	end
end

-- Spins the light mech's barrels for the next `ms`, at the game's speed.
local function spin(m, g, ms)
	local gun, rpm = U.field(m, "gun"), U.field(m, "muzzle_rotate_rpm")
	if not U.valid(gun) or not rpm or valid_thread(U.field(m, "muzzle_rotation_thread")) then return end
	if not g.spinning then
		g.spinning = true
		PlayFX("BarrelRotation", "start", gun, m)
	end
	local turn = rpm * 360 * ms // 1000
	if turn > 135 * 60 then turn = 135 * 60 end -- 180 degrees or more would turn back
	gun:SetAngle(gun:GetVisualAngleLocal() + turn, ms)
end

local function stop_spin(m, g)
	if not g.spinning then return end
	g.spinning = nil
	PlayFX("BarrelRotation", "end", m.gun, m)
	-- Without an attack target the game's own thread slows the barrels to a stop.
	if not valid_thread(m.muzzle_rotation_thread) then
		m.muzzle_rotation_thread = CreateGameTimeThread(m.MuzzleRotationProc, m)
	end
end

-- No target: the gun rests and the torso follows the path again (at the game's next step).
-- A shot under way finishes first.
local function rest(m, g)
	stop_spin(m, g)
	g.target = nil
	if not g.raised or valid_thread(g.shot) then return end
	g.raised = nil
	-- An attack that took over has the gun now.
	if U.field(m, "command") == "WaitAttackTarget" or U.field(m, "attack_target") then return end
	U.call(m, "RestoreWeapon")
	U.call(m, "ResetWeaponOrientation", 1000) -- light mech only
end

-- Stops firing: the mech isn't walking any more, or is gone.
function MG.stop(m)
	local g = MG.state.guns[m]
	if not g then return end
	MG.state.guns[m] = nil
	if valid_thread(g.shot) then DeleteThread(g.shot) end
	g.shot = nil
	if U.valid(m) then rest(m, g) end
end

local function fire(m, g, t, def, gun, pos, visible, all, dist)
	local hit = 100
	if t.combat_mobile then hit = m:GetWeaponHitChance(def) end
	if hit <= 0 then return end
	local uncovered, visibility
	hit, uncovered, visibility = ApplyTargetVisibility(hit, t, pos, visible, all, m, def, false)
	hit = m:ModifyHitChance(hit, t, def, dist) or hit
	local before = hit
	hit = t:AvoidAttackModify(hit, m, def, dist) or hit
	pos = GetFutureTargetPos(t, pos, m:TimeToAttackMoment(def, gun))
	g.shot = CreateGameTimeThread(m.WaitPerformAttack, m, def, gun, t, pos, hit, nil, uncovered, visibility, before - hit)
	MG.state.shots = MG.state.shots + 1
end

-- One aim update of a walking mech.
function MG.aim(m)
	local now = U.game_time()
	local g = MG.state.guns[m]
	if not g then g = {}; MG.state.guns[m] = g end
	local ms = g.time and now - g.time or MG.Config.aim_ms
	if ms <= 0 then return end -- paused
	g.time = now
	local weapon = m:GetAttackWeapons()
	local def = U.weapon_def(weapon)
	if not def then return end
	local range = m:GetAttackRange(def)

	local t, pos, visible, all, dist = g.target, nil, nil, nil, nil
	if t and can_shoot(m, t, weapon) then pos, visible, all, dist = line_of_fire(m, t, range) end
	if now >= (g.search_at or 0) and (not pos or now >= (g.retarget_at or 0)) then
		g.search_at, g.retarget_at = now + MG.Config.search_ms, now + MG.Config.retarget_ms
		local new = MG.pick(m, weapon, range)
		if new and new ~= t then
			t = new
			pos, visible, all, dist = line_of_fire(m, t, range)
		end
		if not pos then t = nil end
	end
	if not t then return rest(m, g) end
	g.target, g.raised = t, true
	if not pos then return end -- lost sight of it: hold the aim until the next search

	local lead = ms < 100 and ms or 100
	local face = type(m.TryOrientWeapon) == "function" and m.TryOrientWeapon or m.FaceAttackTarget
	local time, off = face(m, t, pos, lead, 1000000, 0)
	spin(m, g, ms)
	if not time or (off or 0) > MG.Config.aim_deg * 60 or valid_thread(g.shot) then return end
	local gun = m:EquipWeapon(weapon)
	if m:GetNextAttackTime(weapon) > now then
		m:AimAttack(def, gun, t) -- the gun's own animation between shots
		return
	end
	fire(m, g, t, def, gun, pos, visible, all, dist)
end

-- One pass over all mechs. Returns how many are walking.
function MG.step()
	local walking, is_walking = MG.walking(), {}
	for _, m in ipairs(walking) do
		is_walking[m] = true
		local ok, err = pcall(MG.aim, m)
		if not ok and MG.state.error ~= err then
			MG.state.error = err -- each error once, not 20 times a second
			U.log("MechGunner error: " .. tostring(err))
		end
	end
	local done = {}
	for m in pairs(MG.state.guns) do
		if not is_walking[m] then done[#done + 1] = m end
	end
	for _, m in ipairs(done) do pcall(MG.stop, m) end
	return #walking
end

function MG.active()
	for _, s in ipairs(U.survivors()) do
		if U.in_mech(s) then return true end
	end
	return next(MG.state.guns) ~= nil
end

-- Starts the aiming loop when a mech sets off; it ends once none is walking.
function MG.tick()
	if valid_thread(MG.loop) or MG.step() == 0 then return end
	local create, sleep = U.global("CreateRealTimeThread"), U.global("Sleep")
	if type(create) ~= "function" or type(sleep) ~= "function" then return end
	MG.loop = create(function()
		repeat sleep(MG.Config.aim_ms) until MG.step() == 0
	end)
end

function MG.stats()
	return { shots = MG.state.shots }
end

-- Wraps the combat mech's SetTorsoFace once (marked on the class, as in RangedOnly.patch).
function MG.install()
	local classes = U.global("g_Classes")
	local class = type(classes) == "table" and classes.CombatMech
	if type(class) ~= "table" then return false end
	local mark = rawget(class, "AdvancedCombat_MechGunner")
	if type(mark) ~= "table" then
		local original = class.SetTorsoFace
		if type(original) ~= "function" then return false end
		mark = { original = original }
		class.AdvancedCombat_MechGunner = mark
		class.SetTorsoFace = function(self, ...)
			if mark.aiming(self) then return end
			return mark.original(self, ...)
		end
	end
	-- Only on a move order: a leap or barrage turns the torso itself.
	mark.aiming = function(m)
		local g = MG.state.guns[m]
		return g and g.target and U.field(m, "command") == "CmdGotoPos"
	end
	return true
end

AC.register("MechGunner", MG)
