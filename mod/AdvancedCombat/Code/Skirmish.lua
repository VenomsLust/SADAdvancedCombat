-- Advanced Combat / Skirmish: a "Skirmish" toggle in every survivor's Other restrictions.
--
-- A drafted survivor with it on and a ranged weapon runs while reloading:
--   1. Standing, they shoot as usual.
--   2. While the weapon cools down ("reloading") and an enemy that is after them
--      (its attack_target) is closer than range * (1 - give), they run: away
--      from every active enemy in range, towards ~95% of their range. With
--      ally_cover they take the straightest way out (up to 90 degrees off)
--      that ends inside another drafted ranged survivor's firing range and
--      doesn't pass an enemy on the way; straight away if there is none.
--   3. Just before the weapon is ready (lead_ms), if no pursuer is at their
--      heels (heels_m), they stop, turn and fire at the closest enemy in range.
--      With a pursuer at their heels they keep running, but only for
--      heels_grace_ms past ready: an equally fast pursuer can't keep them
--      from ever shooting.
--   * Reloading with ANY active enemy within crowd_m (after them or not, e.g.
--     a pack charging through the group), they step back_step_m away (same
--     path rules), then turn and fire on arrival or once the weapon is ready;
--     if that enemy turns on them, the step becomes a run.
--   4. They also stop (and fire when ready) once no pursuer is in the danger
--      band any more, or when they reach the end of their run with the weapon
--      ready.
--   * enemies that are idle, eating, sleeping or fleeing are ignored;
--   * survivors under 50% of their normal speed (base + traits; slowed, e.g.
--     by injuries) hold their ground: they can't outrun the bugs anyway;
--   * melee survivors (range under 4 m) are left alone;
--   * a player's order mid-run (anything but our walk) ends our part.
-- Undrafted survivors are left to the game's AI.
--
-- Engine facts (CommonLua/Libs/Camp/Unit.lua, UnitComponents/UnitCombat.lua,
-- Lua/Human.lua, Data/Resource.lua):
-- Weapons have no magazines: AttackCooldown (1.5-6 s of game time, less with
-- skill) separates shots. After a shot UnitCombat:OnTargetAttacked sets
-- weapon_next_attack = GameTime() + cooldown; a timestamp, so it counts down
-- while the unit walks. AttackTargetStep then faces the target, aims and waits
-- for weapon_next_attack before firing.
-- Human.UnitRestrictions lists the Other restrictions; the panel's checkbox
-- calls rfnSetRestriction(id, value), which sets unit[id]. The attack target is
-- the attack_target field (GetAttackTarget exists only in developer builds).
-- Orders are the UI's: TrySetCommandImportance(CmdDraftMode importance,
-- "CmdGotoPos", pos) to walk, TryAttackTargetReason("DirectOrder", t, 904).
--
-- Runs in the Advanced Combat loop (Code/AdvancedCombat.lua, loaded first),
-- which also provides the sandbox-safe helpers (AC.Util).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local SM = AC.Skirmish or {}

SM.Version = "2.3.0"
SM.RESTRICTION_ID = "sad_skirmish" -- the id older SAD Bridge / Skirmish Mode saves used
SM.toggle = SM.RESTRICTION_ID

SM.Config = SM.Config or {
	give = 0.45,              -- run when a pursuer is closer than (1 - give) * range
	keep = 95,                -- run towards this % of range from the nearest enemy
	min_range_m = 4,          -- shorter weapons are melee: no kiting
	slow_pct = 50,            -- below this % of their normal speed: hold ground
	min_run_ms = 800,         -- don't start a run with less reload than this left (game ms)
	lead_ms = 400,            -- stop running this long before the weapon is ready (turn + aim)
	heels_m = 4,              -- a pursuer this close keeps them running ...
	heels_grace_ms = 1500,    -- ... until this long past ready (game ms), then they fire anyway
	min_step = 2500,          -- shortest run (mm)
	ally_cover = true,        -- prefer runs that end inside an ally's firing range ...
	cover_pct = 90,           -- ... within this % of that ally's weapon range
	path_clear_m = 5,         -- a run whose path passes this close to an enemy is cut off
	crowd_m = 5,              -- any active enemy this close (after them or not) ...
	back_step_m = 4,          -- ... makes them step back this far while reloading
}

-- Allowed ranges for AdvancedCombat.set (give 0.2 made fighters walk more than shoot).
SM.Limits = {
	give = { 0.05, 0.6 }, keep = { 50, 100 }, min_range_m = { 0, 100 }, slow_pct = { 0, 100 },
	min_run_ms = { 0, 10000 }, lead_ms = { 0, 3000 }, heels_m = { 0, 20 }, heels_grace_ms = { 0, 10000 },
	min_step = { 0, 20000 }, cover_pct = { 50, 100 }, path_clear_m = { 0, 20 },
	crowd_m = { 0, 20 }, back_step_m = { 1, 15 },
}

local ATTACK_FLAGS = 904 -- COMBAT_FORCE_AGGRESSION | KEEP_TARGET | NO_DISENGAGE | ANY_TARGET

---------------------------------------------------------------- the toggle

function SM.install_restriction()
	return U.install_restriction({
		id = SM.RESTRICTION_ID,
		display_name = U.text(956413115295, "Skirmish"),
		rollover_text = U.text(288779624563, "When drafted with a ranged weapon, run while reloading: when an enemy that is after you comes too close, run between shots, then turn and fire at the closest enemy."),
		condition = function(self)
			local fn = self.IsSkillForbidden
			return not (type(fn) == "function" and fn(self, "Combat"))
		end,
	})
end

---------------------------------------------------------------- helpers

-- A survivor's normal speed: their base Movement with their traits applied
-- (e.g. Hardworking +25%). Temporary effects (darkness -20%, injuries) are
-- left out: they are what slows a survivor down.
function SM.normal_speed(s)
	local speed = U.call(s, "GetBase", "Movement")
	if type(speed) ~= "number" then speed = U.field(s, "base_Movement") end
	if type(speed) ~= "number" or speed <= 0 then speed = 100000 end
	local mods = U.field(s, "modifications")
	local list = type(mods) == "table" and mods.Movement
	if type(list) == "table" then
		for _, m in ipairs(list) do
			local c = type(m) == "table" and m.container
			if type(c) == "table" and U.field(c, "class") == "Trait" then
				speed = (speed + (tonumber(m.add) or 0)) * (tonumber(m.mul) or 1000) // 1000
			end
		end
	end
	return speed
end

-- Slowed (e.g. a lightning injury) below slow_pct of their normal speed:
-- they can't outrun the bugs, so they hold their ground.
function SM.is_slow(s)
	local m = U.field(s, "Movement")
	if type(m) ~= "number" then return false end
	return m * 100 < SM.normal_speed(s) * SM.Config.slow_pct
end

-- The survivor's ranged weapon id (survivors also carry a melee one, e.g.
-- Ranged_ShortBow + Melee_HuntingKnife), or nil.
function SM.ranged_weapon(s)
	local a, b = U.call(s, "GetAttackWeapons")
	for _, id in ipairs({ a, b }) do
		local def = U.weapon_def(id)
		if def and def.AttackType == "ranged" then return id end
	end
end

-- Game ms until the survivor's ranged weapon can fire again (0 = ready).
-- weapon_next_attack is the last weapon used, which may be the melee one.
function SM.reload_left(s)
	local id = SM.ranged_weapon(s)
	local next_attack = id and U.call(s, "GetNextAttackTime", id)
	if type(next_attack) ~= "number" then next_attack = U.field(s, "weapon_next_attack") end
	if type(next_attack) ~= "number" then return 0 end
	local left = next_attack - U.game_time()
	return left > 0 and left or 0
end

-- Drafted, conscious survivors with a ranged weapon: { unit, pos, range }.
-- They can cover a survivor who runs into their firing range.
function SM.allies()
	local out = {}
	for _, s in ipairs(U.survivors()) do
		if U.valid(s) and U.call(s, "IsManuallyControlled") and not U.call(s, "IsUnconscious")
			and not U.call(s, "IsDead") and not U.in_mech(s) then
			local r, p = U.call(s, "GetAttackRange"), U.pos_of(s)
			if p and type(r) == "number" and r >= SM.Config.min_range_m * 1000 then
				out[#out + 1] = { unit = s, pos = p, range = r }
			end
		end
	end
	return out
end

-- Is the point inside the firing range of an ally (other than `self_unit`)?
local function covered(pt, self_unit, allies)
	for _, a in ipairs(allies or {}) do
		if a.unit ~= self_unit then
			local d = U.dist(pt, a.pos)
			if d and d <= a.range * SM.Config.cover_pct // 100 then return true end
		end
	end
	return false
end

-- Does the path from p to q pass within `clear` of an enemy? The first fifth
-- of the way doesn't count: the pursuer they are running from is there.
local function cut_off(p, q, enemies, clear)
	local dx, dy = q.x - p.x, q.y - p.y
	local len2 = dx * dx + dy * dy
	if len2 == 0 then return false end
	for _, e in ipairs(enemies) do
		local t = ((e.pos.x - p.x) * dx + (e.pos.y - p.y) * dy) * 1000 // len2 -- 0..1000 along the path
		if t > 200 then
			if t > 1000 then t = 1000 end
			local d = U.dist({ x = p.x + dx * t // 1000, y = p.y + dy * t // 1000 }, e.pos)
			if d and d < clear then return true end
		end
	end
	return false
end

-- Turns to try off the straight-away direction, smallest first: cos, sin (x1000)
-- of 30, 60 and 90 degrees to either side. All still lead away from the enemies.
local TURNS = { { 866, 500 }, { 866, -500 }, { 500, 866 }, { 500, -866 }, { 0, 1000 }, { 0, -1000 } }

-- The point to run to: away from the enemies within `range` (closer ones
-- count more), far enough that the nearest ends up at `keep`. With allies
-- (SM.allies()), the straightest way out that ends inside an ally's firing
-- range and isn't cut off by an enemy on the way; straight away when there
-- is none (e.g. the allies are on the enemies' side). Returns the point and
-- whether it is covered by an ally.
function SM.kite_point(pos, enemies, range, keep, self_unit, allies, fixed_step)
	local vx, vy, nearest = 0, 0, nil
	for _, e in ipairs(enemies) do
		local d = U.dist(pos, e.pos)
		if d and d < range then
			if not nearest or d < nearest then nearest = d end
			local w = range - d
			local len = d > 0 and d or 1
			vx = vx + (pos.x - e.pos.x) * w // len
			vy = vy + (pos.y - e.pos.y) * w // len
		end
	end
	if not nearest then return nil end
	local len = U.isqrt(vx * vx + vy * vy)
	if len == 0 then vx, vy, len = 0, 1000, 1000 end
	local step = keep - nearest
	if step < SM.Config.min_step then step = SM.Config.min_step end
	if fixed_step then step = fixed_step end
	local straight = { x = pos.x + vx * step // len, y = pos.y + vy * step // len }
	if not (SM.Config.ally_cover and allies and #allies > 0) then return straight, false end
	local clear = SM.Config.path_clear_m * 1000
	if covered(straight, self_unit, allies) and not cut_off(pos, straight, enemies, clear) then
		return straight, true
	end
	for _, t in ipairs(TURNS) do
		local rx = (vx * t[1] - vy * t[2]) // 1000
		local ry = (vx * t[2] + vy * t[1]) // 1000
		local q = { x = pos.x + rx * step // len, y = pos.y + ry * step // len }
		if covered(q, self_unit, allies) and not cut_off(pos, q, enemies, clear) then
			return q, true
		end
	end
	return straight, false
end

-- The nearest active enemy that is after `s`, and its distance.
local function nearest_pursuer(s, pos, active)
	local best, best_d
	for _, e in ipairs(active) do
		if U.target_of(e.obj) == s then
			local d = U.dist(pos, e.pos)
			if d and (not best_d or d < best_d) then best, best_d = e.obj, d end
		end
	end
	return best, best_d
end

-- Distance to the nearest active enemy (huge when none).
local function nearest_active(pos, active)
	local best = 1e12
	for _, e in ipairs(active) do
		local d = U.dist(pos, e.pos)
		if d and d < best then best = d end
	end
	return best
end

-- The closest active enemy within `range`, or nil.
local function closest_in_range(pos, active, range)
	local best, best_d
	for _, e in ipairs(active) do
		local d = U.dist(pos, e.pos)
		if d and d <= range and (not best_d or d < best_d) then best, best_d = e.obj, d end
	end
	return best
end

-- Per-survivor state, keyed by the unit (weak keys: dead units drop out):
-- run[s] = { target = the target before the run, ready_at = game time the
-- weapon became ready while running (or nil) }.
local weak = U.weak
SM.state = SM.state or { run = weak(), runs = 0, forced = 0, shots = 0, covered = 0, back_steps = 0 }

local function attack(s, t)
	return U.call(s, "TryAttackTargetReason", "DirectOrder", t, ATTACK_FLAGS)
end

-- Drafted survivors with the toggle on.
function SM.fighters()
	return U.drafted_with(SM.toggle)
end

---------------------------------------------------------------- the cycle

-- Ends a run: turn and fire at the closest enemy in range (else the target
-- they had), or just stop where they are.
local function stop_run(s, run, pos, active, range, imp)
	SM.state.run[s] = nil
	local t = closest_in_range(pos, active, range)
	if not t and U.valid(run.target) and not U.call(run.target, "IsDead") then t = run.target end
	if t then
		attack(s, t)
		SM.state.shots = SM.state.shots + 1
	else
		U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode")
	end
end

-- Starts (or continues) a run; with `step` (mm) a short back-off step instead.
local function start_run(s, pos, active, range, imp, allies, step)
	local to, cover = SM.kite_point(pos, active, range, range * SM.Config.keep // 100, s, allies, step)
	if not to then return false end
	local target = U.target_of(s)
	if not U.call(s, "TrySetCommandImportance", imp, "CmdGotoPos", U.walkable(to.x, to.y)) then return false end
	local run = SM.state.run[s] or {}
	if not run.target then run.target = U.valid(target) and target or nil end
	run.step = step and true or nil
	SM.state.run[s] = run
	if cover then SM.state.covered = SM.state.covered + 1 end
	return true
end

-- One pass. Returns how many survivors started (or continued) a run.
function SM.tick()
	local fighters = SM.fighters()
	local st = SM.state
	if #fighters == 0 then return 0 end
	local cfg = SM.Config
	local imp = U.draft_importance()
	local active = {}
	for _, e in ipairs(U.enemies()) do
		if e.active then active[#active + 1] = e end
	end
	local now = U.game_time()
	local allies = cfg.ally_cover and SM.allies() or nil
	local n = 0
	for _, s in ipairs(fighters) do
		local range = U.call(s, "GetAttackRange")
		local cmd = U.field(s, "command")
		local pos = U.pos_of(s)
		local run = st.run[s]
		if run and cmd ~= "CmdGotoPos" and cmd ~= "CmdDraftMode" then
			st.run[s] = nil -- the player (or the game) gave another order: theirs now
		elseif #active == 0 then
			-- Fight over: anyone still running stops where they are.
			if run then
				st.run[s] = nil
				if cmd == "CmdGotoPos" then U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode") end
			end
		elseif not (type(range) == "number" and range >= cfg.min_range_m * 1000 and pos) or SM.is_slow(s) then
			-- Melee, slowed (e.g. a lightning injury) or nowhere: stand and fight.
			if run then stop_run(s, run, pos or { x = 0, y = 0 }, pos and active or {}, range or 0, imp) end
		else
			local left = SM.reload_left(s)
			local _, pd = nearest_pursuer(s, pos, active)
			local close = range * (100 - (cfg.give * 100) // 1) // 100
			local danger = pd and pd < close
			if run and run.step and danger then run.step = nil end -- the bug turned on them: a real run now
			if run and run.step then
				-- Back-off step: done on arrival or once the weapon is ready.
				if left <= cfg.lead_ms or cmd == "CmdDraftMode" then
					stop_run(s, run, pos, active, range, imp)
				else
					n = n + 1
				end
			elseif run then
				local ready = left <= cfg.lead_ms
				if ready and not run.ready_at then run.ready_at = now end
				local heels = pd and pd < cfg.heels_m * 1000
				local grace_over = run.ready_at and now - run.ready_at >= cfg.heels_grace_ms
				if not danger or (ready and (not heels or grace_over)) then
					if ready and heels then st.forced = st.forced + 1 end
					stop_run(s, run, pos, active, range, imp)
				elseif cmd == "CmdDraftMode" then
					-- End of the run, still reloading and chased: run on.
					if start_run(s, pos, active, range, imp, allies) then n = n + 1 else stop_run(s, run, pos, active, range, imp) end
				else
					n = n + 1 -- still running
				end
			elseif cmd ~= "CmdGotoPos" and danger and left >= cfg.min_run_ms then
				-- Just fired (reloading) with a pursuer too close: run.
				if start_run(s, pos, active, range, imp, allies) then
					st.runs = st.runs + 1
					n = n + 1
				end
			elseif cmd ~= "CmdGotoPos" and left >= cfg.min_run_ms
				and nearest_active(pos, active) < cfg.crowd_m * 1000 then
				-- Reloading with any bug too close (after them or not): a few steps back.
				if start_run(s, pos, active, range, imp, allies, cfg.back_step_m * 1000) then
					st.back_steps = st.back_steps + 1
					n = n + 1
				end
			end
		end
	end
	return n
end

---------------------------------------------------------------- registration

-- True while the survivor is running (others shouldn't re-order them).
function SM.is_stepping(unit)
	return SM.state.run[unit] ~= nil
end

function SM.stats()
	return { steps_back = SM.state.runs, pinned = SM.state.forced, shots = SM.state.shots,
		covered_runs = SM.state.covered, back_steps = SM.state.back_steps }
end

-- Tick only while some survivor has the toggle on.
function SM.active()
	return U.any_with(SM.toggle)
end

SM.install = SM.install_restriction
AC.register("Skirmish", SM)
