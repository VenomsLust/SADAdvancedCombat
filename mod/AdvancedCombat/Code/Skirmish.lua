-- Advanced Combat / Skirmish: a "Skirmish" toggle in every survivor's Other restrictions.
--
-- A survivor with it on and a ranged weapon, in combat (drafted, or undrafted
-- and fighting: e.g. Fight back attackers), stays near their maximum range: they
-- back off while reloading and stop to shoot once reloaded:
--   1. Standing, they shoot as usual.
--   2. While the weapon cools down ("reloading") and an enemy that is after them
--      (its attack_target) is closer than 93% of their range, they run: away
--      from every active enemy in range, towards 93-98% of their range. With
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
--   4. They also stop (and fire when ready) once no pursuer is closer than
--      the distance the run was for, or when they reach the end of their run with the weapon
--      ready.
--   * enemies that are idle, eating, sleeping or fleeing are ignored;
--   * survivors under 50% of their normal speed (base + traits; slowed, e.g.
--     by injuries) hold their ground: they can't outrun the bugs anyway;
--   * melee survivors (range under 4 m) are left alone;
--   * a player's order mid-run (anything but our walk) ends our part.
-- Towers (FortificationTower, the game's "elevated shooting platform"):
--   * with a vacant tower within tower_m, their runs and steps back head for
--     it instead of straight away: a run goes all the way, to its Slab spot,
--     which climbs it (the game's Climb order walks there too); a step goes
--     back_step_m towards it, or up if it's that close. The usual rules still
--     end a run (weapon ready, no pursuer near), except in the last
--     tower_finish_m. On top they turn and fire. No danger, no run: they don't
--     go up a tower just for being drafted. Vacant: usable, nobody on it, no
--     other Skirmish survivor heading up, and the way there isn't cut off by an
--     enemy. A tower they couldn't get up is skipped for tower_retry_ms;
--   * on a tower they stay until you order them off or undraft them: no runs,
--     no steps back, and the game doesn't move
--     them in combat either. AttackTargetStep moves a fighter whenever
--     CanMoveInCombat() (undrafted always; drafted with COMBAT_FORCE_AGGRESSION):
--     away from an enemy too close (COMBAT_MOVE_AWAY), around for a line of
--     fire, or to the knife's reach, all of which take them down. So
--     Human.CanMoveInCombat is wrapped to say no for them, and Ranged Weapons
--     Only's filter keeps the knife out of their weapon choice. With no line of
--     fire they hold rather than climb down. Undrafted survivors go back to
--     work when the fight is over, as the game has them do.
-- Undrafted survivors who aren't fighting (working, fleeing) are left to the
-- game's AI.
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

SM.Version = "2.6.0"
SM.RESTRICTION_ID = "sad_skirmish" -- the id older SAD Bridge / Skirmish Mode saves used
SM.toggle = SM.RESTRICTION_ID

SM.Config = SM.Config or {
	keep_min = 93,            -- run when a pursuer is closer than this % of range ...
	keep_max = 98,            -- ... to between keep_min and this % of it, picked anew for each run
	min_range_m = 4,          -- shorter weapons are melee: no kiting
	slow_pct = 50,            -- below this % of their normal speed: hold ground
	min_run_ms = 800,         -- don't start a run with less reload than this left (game ms)
	lead_ms = 400,            -- stop running this long before the weapon is ready (turn + aim)
	heels_m = 4,              -- a pursuer this close keeps them running ...
	heels_grace_ms = 1500,    -- ... until this long past ready (game ms), then they fire anyway
	min_step = 2500,          -- shortest run (mm), unless it would end beyond keep_max
	ally_cover = true,        -- prefer runs that end inside an ally's firing range ...
	cover_pct = 90,           -- ... within this % of that ally's weapon range
	path_clear_m = 5,         -- a run whose path passes this close to an enemy is cut off
	crowd_m = 5,              -- any active enemy this close (after them or not) ...
	back_step_m = 4,          -- ... makes them step back this far while reloading
	towers = true,            -- run towards a vacant tower nearby, climb it, and stay on it
	tower_m = 20,             -- how far away a tower counts as nearby
	tower_finish_m = 3,       -- this close to the top, a run towards it isn't cut short
	tower_retry_ms = 10000,   -- a tower they couldn't get up is skipped this long (game ms)
}

-- Allowed ranges for AdvancedCombat.set.
SM.Limits = {
	keep_min = { 50, 100 }, keep_max = { 50, 100 }, min_range_m = { 0, 100 }, slow_pct = { 0, 100 },
	min_run_ms = { 0, 10000 }, lead_ms = { 0, 3000 }, heels_m = { 0, 20 }, heels_grace_ms = { 0, 10000 },
	min_step = { 0, 20000 }, cover_pct = { 50, 100 }, path_clear_m = { 0, 20 },
	crowd_m = { 0, 20 }, back_step_m = { 1, 15 }, tower_m = { 0, 100 }, tower_finish_m = { 0, 20 }, tower_retry_ms = { 0, 60000 },
}

local ATTACK_FLAGS = 904 -- COMBAT_FORCE_AGGRESSION | KEEP_TARGET | NO_DISENGAGE | ANY_TARGET

---------------------------------------------------------------- the toggle

function SM.install_restriction()
	return U.install_restriction({
		id = SM.RESTRICTION_ID,
		display_name = U.text(956413115295, "Skirmish"),
		rollover_text = U.text(288779624563, "In combat with a ranged weapon, run while reloading: when an enemy that is after you comes too close, run between shots, then turn and fire at the closest enemy. With a vacant tower nearby, run towards it, climb it and hold it."),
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

-- Conscious survivors in combat (drafted, or fighting) with a ranged weapon:
-- { unit, pos, range }. They can cover a survivor who runs into their firing range.
function SM.allies()
	local out = {}
	for _, s in ipairs(U.survivors()) do
		if U.valid(s) and (U.call(s, "IsManuallyControlled") or U.fighting(s)) and not U.call(s, "IsUnconscious")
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
	if step < SM.Config.min_step then
		-- Not out of their own firing range: they'd have to walk back to shoot.
		local most = range * SM.Config.keep_max // 100 - nearest
		step = most < SM.Config.min_step and (most > step and most or step) or SM.Config.min_step
	end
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
-- run.tower = the tower they are heading up. failed[s][tower] = game time they
-- couldn't get up it.
SM.state = SM.state or {}
SM.state.run = SM.state.run or weak()
SM.state.failed = SM.state.failed or weak()
for _, k in ipairs({ "runs", "forced", "shots", "covered", "back_steps", "tower_trips" }) do
	SM.state[k] = SM.state[k] or 0
end

local function attack(s, t)
	return U.call(s, "TryAttackTargetReason", "DirectOrder", t, ATTACK_FLAGS)
end

-- Survivors with the toggle on in combat: drafted, or undrafted and fighting
-- (or on one of our runs, which takes them out of the attack command), not
-- fleeing. Conscious, alive, not piloting a mech.
function SM.fighters()
	local out = {}
	for _, s in ipairs(U.survivors()) do
		if U.valid(s) and U.field(s, SM.toggle) == true and not U.call(s, "IsUnconscious")
			and not U.call(s, "IsDead") and not U.in_mech(s)
			and (U.call(s, "IsManuallyControlled")
				or (not U.field(s, "fleeing") and (U.fighting(s) or SM.state.run[s]))) then
			out[#out + 1] = s
		end
	end
	return out
end

---------------------------------------------------------------- towers

-- Towers within r of pos (the game's MapGet), or {}.
function SM.towers_near(pos, r)
	local get = U.global("MapGet")
	if type(get) ~= "function" then return {} end
	local ok, list = pcall(get, U.point(pos.x, pos.y), r, "FortificationTower")
	return ok and type(list) == "table" and list or {}
end

-- Where a survivor stands on the tower: its Slab spot (the game's Climb order
-- walks there), else its position. { x, y } and the engine point.
function SM.tower_spot(t)
	local idx = U.call(t, "GetSpotBeginIndex", "Slab")
	local p = type(idx) == "number" and idx >= 0 and U.call(t, "GetSpotLocPos", idx) or nil
	if not U.xy(p) then p = U.call(t, "GetPos") end
	return U.xy(p), p
end

-- Can `s` go up tower t: built, usable, nobody else on it or heading there?
function SM.tower_free(t, s)
	if not U.valid(t) then return false end
	if type(t.IsManuallyInteractable) == "function" and not U.call(t, "IsManuallyInteractable", s) then
		return false
	end
	if type(t.IsConstructionFinished) == "function" and not U.call(t, "IsConstructionFinished") then
		return false
	end
	for _, u in ipairs(U.call(t, "GetSupportedUnits") or {}) do
		if u ~= s then return false end
	end
	for _, u in ipairs(U.survivors()) do
		if u ~= s and U.field(u, "on_tower") == t then return false end
	end
	for u, run in pairs(SM.state.run) do
		if u ~= s and run.tower == t then return false end
	end
	return true
end

-- The closest vacant tower within tower_m that s can reach without passing an
-- enemy (and hasn't failed to get up lately): the tower, its spot (engine
-- point and { x, y }) and how far that is; or nil.
function SM.pick_tower(s, pos, active)
	local cfg = SM.Config
	local failed = SM.state.failed[s]
	local now = U.game_time()
	local clear = cfg.path_clear_m * 1000
	local best, best_spot, best_pt, best_d
	for _, t in ipairs(SM.towers_near(pos, cfg.tower_m * 1000)) do
		local when = failed and failed[t]
		if not (when and now - when < cfg.tower_retry_ms) and SM.tower_free(t, s) then
			local spot, pt = SM.tower_spot(t)
			local d = spot and U.dist(pos, spot)
			if d and d <= cfg.tower_m * 1000 and (not best_d or d < best_d)
				and not cut_off(pos, spot, active, clear) then
				best, best_spot, best_pt, best_d = t, spot, pt, d
			end
		end
	end
	return best, best_pt, best_spot, best_d
end

---------------------------------------------------------------- the cycle

-- Ends a run: turn and fire at the closest enemy in range (else the target
-- they had, unless on a tower: chasing it would take them down), or just stop
-- where they are (drafted; undrafted go back to the game's AI).
local function stop_run(s, run, pos, active, range, imp)
	SM.state.run[s] = nil
	local t = closest_in_range(pos, active, range)
	if not t and not U.on_tower(s) and U.valid(run.target) and not U.call(run.target, "IsDead")
		and not U.spared(run.target) then
		t = run.target
	end
	if t then
		attack(s, t)
		SM.state.shots = SM.state.shots + 1
	elseif U.call(s, "IsManuallyControlled") then
		U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode")
	end
end

-- How far from the nearest enemy this run should end (mm): a random point between
-- keep_min and keep_max % of range.
function SM.keep_dist(s, range)
	local lo = range * SM.Config.keep_min // 100
	local hi = range * SM.Config.keep_max // 100
	if hi <= lo then return lo end
	local r = U.call(s, "Random", hi - lo + 1, "AdvancedCombat_Skirmish")
	return lo + (type(r) == "number" and r or (hi - lo) // 2)
end

-- Starts (or continues) a run; with `step` (mm) a short back-off step instead.
-- With a vacant tower nearby the run heads for it: a run all the way up, a
-- step `step` towards it (or up, if it's that close).
local function start_run(s, pos, active, range, imp, allies, step)
	local tower, to_pt, cover
	local keep = SM.keep_dist(s, range)
	local t, pt, spot, d
	if SM.Config.towers then t, pt, spot, d = SM.pick_tower(s, pos, active) end
	if t and (not step or d <= step) then
		tower, to_pt = t, pt
	elseif t then
		local q = { x = pos.x + (spot.x - pos.x) * step // d, y = pos.y + (spot.y - pos.y) * step // d }
		to_pt = U.walkable(q.x, q.y)
	else
		local to
		to, cover = SM.kite_point(pos, active, range, keep, s, allies, step)
		if not to then return false end
		to_pt = U.walkable(to.x, to.y)
	end
	local target = U.target_of(s)
	if not U.call(s, "TrySetCommandImportance", imp, "CmdGotoPos", to_pt) then return false end
	local run = SM.state.run[s] or {}
	if not run.target then run.target = U.valid(target) and target or nil end
	run.step = step and true or nil
	run.keep = keep
	run.tower, run.spot = tower, tower and spot or nil
	SM.state.run[s] = run
	if tower then SM.state.tower_trips = SM.state.tower_trips + 1 end
	if cover then SM.state.covered = SM.state.covered + 1 end
	return true
end

-- One pass. Returns how many survivors started (or continued) a run or a climb.
function SM.tick()
	local fighters = SM.fighters()
	local st = SM.state
	-- Runs of survivors no longer in combat (undrafted and fleeing, toggle off, ...): theirs now.
	local in_fight = {}
	for _, s in ipairs(fighters) do in_fight[s] = true end
	for s in pairs(st.run) do
		if not in_fight[s] then st.run[s] = nil end
	end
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
		local drafted = U.call(s, "IsManuallyControlled") and true or false
		local range = U.call(s, "GetAttackRange")
		local cmd = U.field(s, "command")
		local pos = U.pos_of(s)
		local run = st.run[s]
		local walking = cmd == "CmdGotoPos"
		-- At the end of our walk: drafted, back in draft mode; undrafted, the game
		-- has already moved on (Idle, then their work).
		local arrived = not walking and (not drafted or cmd == "CmdDraftMode")
		local tower = U.on_tower(s)
		if run and not walking and not arrived then
			st.run[s] = nil -- the player (or the game) gave another order: theirs now
		elseif #active == 0 then
			-- Fight over: anyone still running stops where they are.
			if run then
				st.run[s] = nil
				if walking and drafted then U.call(s, "TrySetCommandImportance", imp, "CmdDraftMode") end
			end
		elseif not (type(range) == "number" and range >= cfg.min_range_m * 1000 and pos) or SM.is_slow(s) then
			-- Melee, slowed (e.g. a lightning injury) or nowhere: stand and fight.
			if run then stop_run(s, run, pos or { x = 0, y = 0 }, pos and active or {}, range or 0, imp) end
		elseif run and run.tower then
			-- Running up a tower: on top (or stopped short), turn and fire. Near
			-- the top, finish the climb; before that the usual rules end the run.
			-- Someone else got there first: an ordinary run from here.
			if tower == run.tower or arrived then
				if tower ~= run.tower then
					st.failed[s] = st.failed[s] or {}
					st.failed[s][run.tower] = now
				end
				stop_run(s, run, pos, active, range, imp)
			elseif SM.tower_free(run.tower, s) and U.dist(pos, run.spot) <= cfg.tower_finish_m * 1000 then
				n = n + 1
			else
				if not SM.tower_free(run.tower, s) then run.tower, run.spot = nil, nil end
				n = n + SM.kite(s, run, pos, active, range, imp, allies, arrived, walking, now)
			end
		elseif tower then
			-- On a tower: hold it. No runs, no steps back.
			if run then stop_run(s, run, pos, active, range, imp) end
		else
			n = n + SM.kite(s, run, pos, active, range, imp, allies, arrived, walking, now)
		end
	end
	return n
end

-- Running while reloading (off a tower). Returns 1 if they started or
-- continued a run, else 0.
function SM.kite(s, run, pos, active, range, imp, allies, arrived, walking, now)
	local cfg, st = SM.Config, SM.state
	local left = SM.reload_left(s)
	local _, pd = nearest_pursuer(s, pos, active)
	-- Closer than keep_min starts a run; once running, they go on to the distance it was for.
	local danger = pd and pd < (run and not run.step and run.keep or range * cfg.keep_min // 100)
	if run and run.step and danger then run.step = nil end -- the bug turned on them: a real run now
	if run and run.step then
		-- Back-off step: done on arrival or once the weapon is ready.
		if left <= cfg.lead_ms or arrived then
			stop_run(s, run, pos, active, range, imp)
			return 0
		end
		return 1
	elseif run then
		local ready = left <= cfg.lead_ms
		if ready and not run.ready_at then run.ready_at = now end
		local heels = pd and pd < cfg.heels_m * 1000
		local grace_over = run.ready_at and now - run.ready_at >= cfg.heels_grace_ms
		if not danger or (ready and (not heels or grace_over)) then
			if ready and heels then st.forced = st.forced + 1 end
			stop_run(s, run, pos, active, range, imp)
			return 0
		elseif arrived then
			-- End of the run, still reloading and chased: run on.
			if start_run(s, pos, active, range, imp, allies) then return 1 end
			stop_run(s, run, pos, active, range, imp)
			return 0
		end
		return 1 -- still running
	elseif not walking and danger and left >= cfg.min_run_ms then
		-- Just fired (reloading) with a pursuer too close: run.
		if start_run(s, pos, active, range, imp, allies) then
			st.runs = st.runs + 1
			return 1
		end
	elseif not walking and left >= cfg.min_run_ms
		and nearest_active(pos, active) < cfg.crowd_m * 1000 then
		-- Reloading with any bug too close (after them or not): a few steps back.
		if start_run(s, pos, active, range, imp, allies, cfg.back_step_m * 1000) then
			st.back_steps = st.back_steps + 1
			return 1
		end
	end
	return 0
end

---------------------------------------------------------------- registration

-- True while the survivor is running (others shouldn't re-order them).
function SM.is_stepping(unit)
	return SM.state.run[unit] ~= nil
end

function SM.stats()
	return { steps_back = SM.state.runs, pinned = SM.state.forced, shots = SM.state.shots,
		covered_runs = SM.state.covered, back_steps = SM.state.back_steps, tower_trips = SM.state.tower_trips }
end

-- Tick only while some survivor has the toggle on.
function SM.active()
	return U.any_with(SM.toggle)
end

-- Holding a tower: Skirmish on (and towers), standing on one. The game must
-- not move them in combat, and they shoot rather than use the knife.
function SM.holds_tower(s)
	return SM.Config.towers and U.field(s, SM.toggle) == true and U.on_tower(s) ~= nil
end

-- Wraps Human.CanMoveInCombat once, the way Ranged Weapons Only wraps
-- GetAttackWeapons: the marker on the class keeps a reload (or another mod
-- wrapping over ours) from wrapping twice; the wrapper calls the check stored
-- on the marker, which every patch() refreshes. Returns true once in place.
function SM.patch()
	local classes = U.global("g_Classes")
	local human = type(classes) == "table" and classes.Human
	if type(human) ~= "table" then return false end
	local current = rawget(human, "CanMoveInCombat")
	if type(current) ~= "function" then return false end
	local m = rawget(human, "AdvancedCombat_SkirmishTower")
	if type(m) ~= "table" then
		m = { original = current }
		m.wrapper = function(self, ...)
			if m.holds(self) then return false end
			return m.original(self, ...)
		end
		human.AdvancedCombat_SkirmishTower = m
		human.CanMoveInCombat = m.wrapper
	end
	m.holds = function(s)
		local ok, r = pcall(SM.holds_tower, s)
		return ok and r
	end
	return true
end

function SM.install()
	local ok = SM.install_restriction()
	return SM.patch() and ok
end
AC.register("Skirmish", SM)
