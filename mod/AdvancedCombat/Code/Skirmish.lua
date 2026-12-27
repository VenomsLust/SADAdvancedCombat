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
--   * Fast weapons (cooldown under fast_ms: e.g. a skilled survivor's laser
--     pistol, 1-1.8 s; Sniper Eye halves any cooldown) leave no time to turn and
--     run between two shots. Those survivors fall back for fall_back_ms instead, past the
--     point their weapon is ready, then stand and shoot for at least stand_ms,
--     or only one shot with a pursuer within near_pct of their range;
--   * busy with another target (e.g. chasing one that flees, which the attack
--     flags make them stick to) while a pursuer is within near_pct of their
--     range, they turn on the pursuer;
--   * a run needs a way there: a spot that is walled off, or only reached by a
--     detour, is swapped for one up to 90 degrees off. With none they stand
--     and shoot (CmdGotoPos to an unreachable spot idles for a second);
--   * all that is for enemies they outrange. Inside a shooter's own range
--     (e.g. a Shrieker's 14 m) a fast weapon also gets only one shot before they
--     fall back. Backing away from an enemy that matches or outranges them only
--     gives up their own shots, and a flying shooter follows: from those they
--     seek cover instead (seek_cover), and stand and shoot if there is none or
--     the weapon ignores it (AffectedByCover, e.g. a vulture's stones);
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
-- Cover: ApplyTargetVisibility scales a shot's hit chance by the share of the
-- target's body spots the shooter sees (NearestSpotPos). Trees and leafy bushes
-- block that (as do walls, but only trees and bushes are looked at); right behind a trunk nothing shows, but they can't shoot
-- either, and the attack command walks them out for a line of fire. So: a spot
-- that hides part of the body with a clear line from the eyes. TestPointsLOS
-- (points, point, flags) gives the points in sight, so spots can be judged from afar.
--
-- Runs in the Advanced Combat loop (Code/AdvancedCombat.lua, loaded first),
-- which also provides the sandbox-safe helpers (AC.Util).

local AC = rawget(_G, "AdvancedCombat")
local U = AC.Util

local SM = AC.Skirmish or {}

SM.Version = "2.11.0"
SM.RESTRICTION_ID = "sad_skirmish" -- the id older SAD Bridge / Skirmish Mode saves used
SM.toggle = SM.RESTRICTION_ID
SM.game_time = true -- tick at the same game-time rate at every game speed (cooldowns are game time)

SM.Config = SM.Config or {
	keep_min = 93,            -- run when a pursuer is closer than this % of range ...
	keep_max = 98,            -- ... to between keep_min and this % of it, picked anew for each run
	min_range_m = 4,          -- shorter weapons are melee: no kiting
	slow_pct = 50,            -- below this % of their normal speed: hold ground
	min_run_ms = 800,         -- don't start a run with less reload than this left (game ms)
	fast_ms = 1800,           -- a weapon with a shorter cooldown than this is fast: fall back over several shots ...
	fall_back_ms = 1500,      -- ... for this long (game ms) ...
	stand_ms = 2000,          -- ... then stand and shoot at least this long (game ms)
	near_pct = 60,            -- ... but only one shot with a pursuer closer than this % of range
	defend_ms = 1000,         -- turn on a pursuer that close at most this often (game ms)
	detour_pct = 150,         -- a run whose way is longer than this % of the straight line is blocked
	blocked_retry_ms = 1000,  -- with nowhere to run, look again after this long (game ms)
	lead_ms = 400,            -- stop running this long before the weapon is ready (turn + aim)
	heels_m = 4,              -- a pursuer this close keeps them running ...
	heels_grace_ms = 1500,    -- ... until this long past ready (game ms), then they fire anyway
	min_step = 2500,          -- shortest run (mm), unless it would end beyond keep_max
	ally_cover = true,        -- prefer runs that end inside an ally's firing range ...
	cover_pct = 90,           -- ... within this % of that ally's weapon range
	path_clear_m = 5,         -- a run whose path passes this close to an enemy is cut off
	crowd_m = 5,              -- any active enemy this close (after them or not) ...
	back_step_m = 4,          -- ... makes them step back this far while reloading
	reach_margin_m = 1,       -- inside a shooter's range plus this: fall back after one shot
	seek_cover = true,        -- take cover from shooters that match or outrange them, or fly
	cover_m = 30,             -- how far away to look for trees and bushes to take cover at
	cover_gain_pct = 30,      -- only move for a spot that hides at least this much more of them
	cover_every_ms = 3000,    -- look for (better) cover at most this often (game ms)
	cover_finish_m = 3,       -- this close to the cover, get there before firing
	towers = true,            -- run towards a vacant tower nearby, climb it, and stay on it
	tower_m = 20,             -- how far away a tower counts as nearby
	tower_finish_m = 3,       -- this close to the top, a run towards it isn't cut short
	tower_retry_ms = 10000,   -- a tower they couldn't get up is skipped this long (game ms)
}

-- Allowed ranges for AdvancedCombat.set.
SM.Limits = {
	keep_min = { 50, 100 }, keep_max = { 50, 100 }, min_range_m = { 0, 100 }, slow_pct = { 0, 100 },
	fast_ms = { 0, 5000 }, fall_back_ms = { 500, 10000 }, stand_ms = { 0, 20000 }, near_pct = { 0, 100 }, defend_ms = { 250, 10000 },
	detour_pct = { 100, 500 }, blocked_retry_ms = { 0, 10000 },
	min_run_ms = { 0, 10000 }, lead_ms = { 0, 3000 }, heels_m = { 0, 20 }, heels_grace_ms = { 0, 10000 },
	min_step = { 0, 20000 }, cover_pct = { 50, 100 }, path_clear_m = { 0, 20 },
	reach_margin_m = { 0, 10 }, cover_m = { 2, 50 }, cover_finish_m = { 0, 20 }, cover_gain_pct = { 5, 100 }, cover_every_ms = { 500, 60000 },
	crowd_m = { 0, 20 }, back_step_m = { 1, 15 }, tower_m = { 0, 100 }, tower_finish_m = { 0, 20 }, tower_retry_ms = { 0, 60000 },
}

---------------------------------------------------------------- the toggle

function SM.install_restriction()
	return U.install_restriction({
		id = SM.RESTRICTION_ID,
		display_name = U.text(956413115295, "Skirmish"),
		rollover_text = U.text(288779624563, "In combat with a ranged weapon, run while reloading: when an enemy that is after you comes too close, run between shots, then turn and fire at the closest enemy. Take cover from shooters that outrange you or fly. With a vacant tower nearby, run towards it, climb it and hold it."),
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

-- Does the ranged weapon reload too fast to run between two shots? (The cooldown
-- with their skill and traits, e.g. Sniper Eye halves it.)
function SM.is_fast(s)
	local def = U.weapon_def(SM.ranged_weapon(s))
	local cooldown = def and U.call(s, "GetWeaponAttackCooldown", def)
	return type(cooldown) == "number" and cooldown < SM.Config.fast_ms
end

-- The engine point for a run from pos to q, or nil when there's no reasonably
-- direct way there (walls, water, the edge of the map).
function SM.reach(s, pos, q)
	local pt = U.walkable(q.x, q.y)
	local at = U.xy(pt)
	local want = U.dist(pos, q)
	local d = at and U.dist(pos, at)
	if not d or d * 2 < want then return nil end -- moved back to about where they stand
	local fn = s.IsCloserWalkDist
	if type(fn) == "function" then
		local ok, near = pcall(fn, s, pt, d * SM.Config.detour_pct // 100 + 1000)
		if ok and not near then return nil end
	end
	return pt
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
-- is none (e.g. the allies are on the enemies' side). With `reach` (q -> engine
-- point or nil) only points they can get to count: straight away, else the
-- straightest way out that isn't cut off, else nil. Returns the point, whether
-- it is covered by an ally, and the engine point.
function SM.kite_point(pos, enemies, range, keep, self_unit, allies, fixed_step, reach)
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
	local ways = { straight }
	for _, t in ipairs(TURNS) do
		local rx = (vx * t[1] - vy * t[2]) // 1000
		local ry = (vx * t[2] + vy * t[1]) // 1000
		ways[#ways + 1] = { x = pos.x + rx * step // len, y = pos.y + ry * step // len }
	end
	local clear = SM.Config.path_clear_m * 1000
	local points = {} -- each way's reach(), looked up once: path searches aren't free
	local function get_to(i)
		if not reach then return true end
		if points[i] == nil then points[i] = reach(ways[i]) or false end
		return points[i]
	end
	if SM.Config.ally_cover and allies and #allies > 0 then
		for i, q in ipairs(ways) do
			if covered(q, self_unit, allies) and not cut_off(pos, q, enemies, clear) and get_to(i) then
				return q, true, reach and points[i]
			end
		end
	end
	for i, q in ipairs(ways) do
		if (i == 1 or not cut_off(pos, q, enemies, clear)) and get_to(i) then
			return q, false, reach and points[i]
		end
	end
	return nil
end

-- Who an enemy is after: its attack target, or, charging in before it has
-- noticed anyone (CmdForcedApproach has no attack_target, and many bugs only see
-- 10-15 m), the target the approach is for.
function SM.quarry(e)
	local t = U.target_of(e)
	if t then return t end
	if U.field(e, "command") == "CmdForcedApproach" then return U.field(e, "forced_aggression_target") end
end

-- An enemy's longest attack range (mm; 0 = unknown) and whether cover helps
-- against that weapon.
function SM.enemy_reach(o)
	local best, ducks = 0, false
	for _, id in ipairs({ U.call(o, "GetAttackWeapons") }) do
		local def = U.weapon_def(id)
		local r = def and U.call(o, "GetAttackRange", def)
		if type(r) == "number" and r > best then
			best, ducks = r, def.AttackType == "ranged" and def.AffectedByCover ~= false
		end
	end
	return best, ducks
end

-- Is backing away from the enemy any use to someone with this range? Not if it
-- matches or outranges them, or is a flying shooter they can take cover from.
local function kiteable(e, range)
	return (e.reach or 0) < range and not (e.flies and e.ducks)
end

-- The nearest active enemy that is after `s`, and its distance.
local function nearest_pursuer(s, pos, active)
	local best, best_d
	for _, e in ipairs(active) do
		if SM.quarry(e.obj) == s then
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
-- weapon became ready while running (or nil), until_at = keep running until this
-- game time, ready or not (fast weapons; or nil) }.
local weak = U.weak
-- run.tower = the tower they are heading up. failed[s][tower] = game time they
-- couldn't get up it.
SM.state = SM.state or {}
SM.state.run = SM.state.run or weak()
SM.state.failed = SM.state.failed or weak()
SM.state.stood = SM.state.stood or weak()     -- game time they last stopped to shoot
SM.state.next_at = SM.state.next_at or weak() -- when their weapon was ready next, as they stopped
SM.state.defended = SM.state.defended or weak() -- game time they last turned on a pursuer
SM.state.bound = SM.state.bound or weak() -- the cover they were heading for when they stopped to fire
SM.state.looked = SM.state.looked or weak() -- game time they last looked for cover
SM.state.blocked = SM.state.blocked or weak() -- game time they last had nowhere to run
for _, k in ipairs({ "runs", "forced", "shots", "covered", "back_steps", "tower_trips", "fall_backs", "no_way", "defends", "cover_trips", "cover_shots" }) do
	SM.state[k] = SM.state[k] or 0
end

local function attack(s, t)
	return U.order_attack(s, t)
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

---------------------------------------------------------------- cover

-- Where a unit shoots from: its aim spot (engine point), or nil.
local function muzzle(o)
	local idx = U.call(o, "GetSpotBeginIndex", U.field(o, "aim_spot") or "Sight")
	local p = type(idx) == "number" and idx >= 0 and U.call(o, "GetSpotLocPos", idx) or nil
	return U.xy(p) and p or nil
end

local function ground_z(x, y)
	local p = U.point(x, y)
	local terr = U.global("terrain")
	for _, fn in ipairs({ U.global("GetWalkableZ") or false, type(terr) == "table" and terr.GetHeight or false }) do
		if type(fn) == "function" then
			local ok, z = pcall(fn, p)
			if ok and type(z) == "number" then return z end
		end
	end
end

-- How many of the points can be seen from `from`, or nil if that can't be told.
local function in_sight(points, from)
	local fn = U.global("TestPointsLOS")
	if type(fn) ~= "function" then return nil end
	local ok, seen = pcall(fn, points, from, 0)
	if not ok then return nil end
	return type(seen) == "table" and #seen or 0
end

local EYES = 1550 -- mm above the ground, standing
-- A standing survivor's body spots ("Target"): { to the side, up }.
local BODY = { { -110, 490 }, { 110, 490 }, { -120, 1200 }, { 120, 1200 }, { 0, 1150 }, { 0, 1540 } }

-- % of someone standing at q (ground height z) the shooters see, on average.
function SM.exposure(q, z, shooters)
	local sum = 0
	for _, e in ipairs(shooters) do
		local d = U.dist(q, e.pos)
		local len = d > 0 and d or 1
		local points = {}
		for i, b in ipairs(BODY) do
			points[i] = U.point(q.x + (q.y - e.pos.y) * b[1] // len, q.y + (e.pos.x - q.x) * b[1] // len, z + b[2])
		end
		local seen = in_sight(points, e.muzzle)
		if not seen then return nil end
		sum = sum + seen * 100 // #points
	end
	return sum // #shooters
end

-- What to take cover at, and where to look (mm behind its middle, as the shooter
-- sees it): in a bush and behind it, behind a trunk.
local COVER = { { class = "Bush", behind = { 0, 900 } }, { class = "Tree", behind = { 900 } } }
local MAX_PLANTS = 40        -- looked at, nearest first
local ENOUGH = 8             -- good spots to choose from

-- Spots to look at: at each tree and bush within r of pos, nearest first.
local function cover_seeds(pos, shooter, r)
	local get = U.global("MapGet")
	if type(get) ~= "function" then return {} end
	local near = {}
	for _, kind in ipairs(COVER) do
		local ok, list = pcall(get, U.point(pos.x, pos.y), r, kind.class)
		for _, o in ipairs(ok and type(list) == "table" and list or {}) do
			local p = U.pos_of(o)
			local d = p and U.dist(p, shooter.pos)
			if d and d > 0 then near[#near + 1] = { p = p, d = d, far = U.dist(pos, p), behind = kind.behind } end
		end
	end
	table.sort(near, function(a, b) return a.far < b.far end)
	local seeds = {}
	for i = 1, #near < MAX_PLANTS and #near or MAX_PLANTS do
		local n = near[i]
		for _, back in ipairs(n.behind) do
			seeds[#seeds + 1] = { x = n.p.x + (n.p.x - shooter.pos.x) * back // n.d,
				y = n.p.y + (n.p.y - shooter.pos.y) * back // n.d }
		end
	end
	return seeds
end

-- The best cover from the shooters within cover_m that they can get to: the
-- engine point, or nil if none hides them cover_gain_pct better than where they
-- stand. With `aim` (the enemy to go on shooting) only spots with it in range and
-- in sight of their eyes: where a seed has no line to it, the edge of what is
-- in the way (the useful strip beside a trunk is only 10-20 cm wide).
function SM.find_cover(s, pos, range, active, shooters, aim)
	local cfg = SM.Config
	local z = ground_z(pos.x, pos.y)
	local now_seen = z and SM.exposure(pos, z, shooters)
	if not now_seen or now_seen < cfg.cover_gain_pct then return nil end
	local aim_pos, aim_at = aim and U.pos_of(aim), aim and muzzle(aim)
	if aim and not (aim_pos and aim_at) then return nil end
	local most = range * cfg.keep_max // 100
	local clear = cfg.path_clear_m * 1000
	local spots = {}
	local function line(x, y) -- a clear line from the eyes to the aim there?
		local h = ground_z(x, y)
		return h ~= nil and in_sight({ U.point(x, y, h + EYES) }, aim_at) == 1
	end
	local function consider(x, y)
		-- The passable point there: cover is a matter of centimetres.
		local q = U.xy(U.walkable(x, y))
		local qz = q and (not aim or U.dist(q, aim_pos) <= most) and ground_z(q.x, q.y)
		if not qz or aim and not line(q.x, q.y) then return end
		local seen = SM.exposure(q, qz, shooters)
		if seen and seen <= now_seen - cfg.cover_gain_pct and not cut_off(pos, q, active, clear) then
			-- The least exposed; a metre farther is worth 2% more hidden.
			spots[#spots + 1] = { q = q, score = seen * 1000 + U.dist(pos, q) * 2 + #spots }
		end
	end
	for _, seed in ipairs(cover_seeds(pos, shooters[1], cfg.cover_m * 1000)) do
		if #spots >= ENOUGH then break end
		if not aim or line(seed.x, seed.y) then
			consider(seed.x, seed.y)
		else
			-- Sideways (as the aim sees it) until the eyes are clear, then back to the edge.
			local d = U.dist(seed, aim_pos)
			local wx, wy = seed.y - aim_pos.y, aim_pos.x - seed.x
			for side = -1, 1, 2 do
				local function at(off) return seed.x + wx * side * off // d, seed.y + wy * side * off // d end
				local hidden, open = 0, nil
				for off = 300, 1500, 300 do
					if line(at(off)) then open = off break end
					hidden = off
				end
				if open then
					for _ = 1, 3 do
						local mid = (hidden + open) // 2
						if line(at(mid)) then open = mid else hidden = mid end
					end
					consider(at(open + 20)) -- a little to spare
				end
			end
		end
	end
	table.sort(spots, function(a, b) return a.score < b.score end)
	for i = 1, #spots < 5 and #spots or 5 do
		local pt = SM.reach(s, pos, spots[i].q)
		if pt and U.dist(U.xy(pt), spots[i].q) <= 50 then return pt end
	end
	return nil
end

-- The enemies after `s` to take cover from: shooters that match or outrange them,
-- or fly, about close enough to shoot. The nearest three.
local function shooters_at(s, pos, active, range)
	local out = {}
	for _, e in ipairs(active) do
		if e.ducks and not kiteable(e, range) and SM.quarry(e.obj) == s then
			local d = U.dist(pos, e.pos)
			if d and d <= e.reach + 5000 then
				out[#out + 1] = { obj = e.obj, pos = e.pos, d = d }
			end
		end
	end
	table.sort(out, function(a, b) return a.d < b.d end)
	local near = {}
	for i = 1, #out do
		out[i].muzzle = #near < 3 and muzzle(out[i].obj) or nil
		if out[i].muzzle then near[#near + 1] = out[i] end
	end
	return near
end

---------------------------------------------------------------- the cycle

-- Ends a run: turn and fire at the closest enemy in range (else the target
-- they had, unless on a tower: chasing it would take them down), or just stop
-- where they are (drafted; undrafted go back to the game's AI).
local function stop_run(s, run, pos, active, range, imp)
	SM.state.run[s] = nil
	SM.state.stood[s] = U.game_time()
	SM.state.next_at[s] = U.game_time() + SM.reload_left(s)
	local t = closest_in_range(pos, active, range)
	-- In cover: the enemy the spot was picked to shoot at. Another may be out of
	-- sight from there, and attacking it would walk them out.
	local aim = run.aim
	if aim and U.valid(aim) and not U.call(aim, "IsDead") and not U.is_fleeing(aim)
		and (U.dist(pos, U.pos_of(aim)) or range + 1) <= range then
		t = aim
	end
	if not t and not U.on_tower(s) and U.valid(run.target) and not U.call(run.target, "IsDead")
		and not U.spared(run.target) then
		t = run.target
	end
	if t then
		attack(s, t)
		-- Back on the target the player gave them: still the player's order.
		if t == run.target and run.players then AC.orders[s] = nil end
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
		to, cover, to_pt = SM.kite_point(pos, active, range, keep, s, allies, step,
			function(q) return SM.reach(s, pos, q) end)
		if not to then
			SM.state.blocked[s] = U.game_time()
			SM.state.no_way = SM.state.no_way + 1
			return false
		end
	end
	local target = U.target_of(s)
	local ours = U.on_our_order(s)
	if not U.call(s, "TrySetCommandImportance", imp, "CmdGotoPos", to_pt) then return false end
	local run = SM.state.run[s] or {}
	if not run.target and U.valid(target) then run.target, run.players = target, not ours end
	run.step = step and true or nil
	run.keep = keep
	run.tower, run.spot = tower, tower and spot or nil
	SM.state.run[s] = run
	SM.state.bound[s] = nil
	if tower then SM.state.tower_trips = SM.state.tower_trips + 1 end
	if cover then SM.state.covered = SM.state.covered + 1 end
	return true
end

-- Walks them to the cover at pt, to go on shooting `aim` from there.
local function go_to_cover(s, pt, aim, imp, now)
	local target = U.target_of(s)
	local ours = U.on_our_order(s)
	if not U.call(s, "TrySetCommandImportance", imp, "CmdGotoPos", pt) then return false end
	local run = { cover = true, aim = aim, pt = pt, spot = U.xy(pt) }
	if U.valid(target) then run.target, run.players = target, not ours end
	-- A fast weapon is ready again at once: skip shots, as when falling back.
	if SM.is_fast(s) then run.until_at = now + SM.Config.fall_back_ms end
	SM.state.run[s] = run
	return true
end

-- A clear line from their eyes to the enemy, in range?
local function can_shoot(pos, range, aim)
	if not (aim and U.valid(aim)) or U.call(aim, "IsDead") then return false end
	if (U.dist(pos, U.pos_of(aim)) or range + 1) > range then return false end
	local z, at = ground_z(pos.x, pos.y), muzzle(aim)
	return z ~= nil and at ~= nil and in_sight({ U.point(pos.x, pos.y, z + EYES) }, at) == 1
end

-- They stopped on the way to cover to fire: go on once they have (or couldn't).
-- Returns true if they went on, false to wait, nil when there's nothing to go on with.
local function go_on_to_cover(s, pos, range, imp, left, now, shooters)
	local st = SM.state
	local b = st.bound[s]
	if not b then return nil end
	if U.field(s, "command_thread") ~= b.thread and not U.on_our_order(s) then
		-- Another order since: the player's, or their target is dead (look again then).
		st.bound[s] = nil
		if not U.valid(b.aim) or U.call(b.aim, "IsDead") then st.looked[s] = nil end
		return nil
	end
	-- Fired: reloading again, for later than when they stopped. Ready isn't enough, they're still aiming.
	local fired = left > 0 and now + left > st.next_at[s]
	if not fired and now - st.stood[s] < SM.Config.stand_ms then return false end
	st.bound[s] = nil
	-- Still good? The shooters may have moved.
	local z, here = ground_z(b.spot.x, b.spot.y), ground_z(pos.x, pos.y)
	local there_seen = z and SM.exposure(b.spot, z, shooters)
	local here_seen = here and SM.exposure(pos, here, shooters)
	if there_seen and here_seen and there_seen <= here_seen - SM.Config.cover_gain_pct
		and can_shoot(b.spot, range, b.aim) then
		if not go_to_cover(s, b.pt, b.aim, imp, now) then return false end
		-- No shot came: all the way this time, not stop and go.
		st.run[s].through = not fired
		return true
	end
	st.looked[s] = nil
	return nil
end

-- Heads for cover from the shooters after them, if there is any better than where
-- they stand. Only between shots or idle, so not while closing in on a target.
local function take_cover(s, pos, active, range, imp, left, now)
	local cfg, st = SM.Config, SM.state
	if not cfg.seek_cover then return false end
	local bound = st.bound[s]
	if not bound and left <= 0 and U.field(s, "command") ~= "CmdDraftMode" then return false end
	if not bound and st.looked[s] and now - st.looked[s] < cfg.cover_every_ms then return false end
	local shooters = shooters_at(s, pos, active, range)
	if #shooters == 0 then
		st.bound[s] = nil
		return false
	end
	if bound then
		local went = go_on_to_cover(s, pos, range, imp, left, now, shooters)
		if went ~= nil then return went end
		if left <= 0 and U.field(s, "command") ~= "CmdDraftMode"
			or st.looked[s] and now - st.looked[s] < cfg.cover_every_ms then return false end
	end
	st.looked[s] = now
	local target = U.target_of(s)
	local aim = U.valid(target) and (U.dist(pos, U.pos_of(target)) or range + 1) <= range and target
		or closest_in_range(pos, active, range)
	local pt = SM.find_cover(s, pos, range, active, shooters, aim)
	if not pt or not go_to_cover(s, pt, aim, imp, now) then return false end
	st.cover_trips = st.cover_trips + 1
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
		if e.active then
			e.reach, e.ducks = SM.enemy_reach(e.obj)
			e.flies = U.field(e.obj, "flying") and true or false
			active[#active + 1] = e
		end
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

-- A pursuer within near_pct of their range while they are after something else
-- (or stand idle, drafted): attack it instead. Their attack orders keep the
-- target, so they'd go on chasing one that flees with the pursuer at their heels.
local function defend(s, pursuer, pd, range, now)
	local cfg, st = SM.Config, SM.state
	if not pursuer or pd >= range * cfg.near_pct // 100 then return end
	if st.defended[s] and now - st.defended[s] < cfg.defend_ms then return end
	local cmd, t = U.field(s, "command"), U.target_of(s)
	if t == pursuer or U.field(s, "attack_target_scheduled") == pursuer then return end
	if cmd == "WaitAttackTarget" then
		-- No target: between two steps of the attack, not ours to interrupt.
		if not U.valid(t) then return end
		-- Another one that's after them, about as close: fine, shoot that.
		local d = SM.quarry(t) == s and U.dist(U.pos_of(s), U.pos_of(t))
		if d and d < pd + 2000 then return end
	elseif cmd ~= "CmdDraftMode" then
		return
	end
	st.defended[s] = now
	attack(s, pursuer)
	st.defends = st.defends + 1
end

-- Running while reloading (off a tower). Returns 1 if they started or
-- continued a run, else 0.
function SM.kite(s, run, pos, active, range, imp, allies, arrived, walking, now)
	local cfg, st = SM.Config, SM.state
	local left = SM.reload_left(s)
	local pursuer, any_d = nearest_pursuer(s, pos, active)
	-- Those they outrange: the ones to stay away from. Is one close enough to shoot?
	local short, in_reach = {}, false
	for _, e in ipairs(active) do
		if kiteable(e, range) then
			short[#short + 1] = e
			if e.ducks and SM.quarry(e.obj) == s
				and (U.dist(pos, e.pos) or 1e12) < e.reach + cfg.reach_margin_m * 1000 then
				in_reach = true
			end
		end
	end
	local _, pd = nearest_pursuer(s, pos, short)
	local ready = left <= cfg.lead_ms
	if run and run.until_at then ready = now >= run.until_at end -- fast weapon: shots are skipped
	if run and run.cover then
		-- On the way to cover: there, no longer needed, or a bug is too close for it.
		if arrived or #shooters_at(s, pos, active, range) == 0
			or pd and pd < range * cfg.near_pct // 100 then
			stop_run(s, run, pos, active, range, imp)
			return 0
		elseif ready and not run.through and U.dist(pos, run.spot) > cfg.cover_finish_m * 1000 and can_shoot(pos, range, run.aim) then
			-- A long way: turn and fire, then go on.
			stop_run(s, run, pos, active, range, imp)
			st.bound[s] = { pt = run.pt, spot = run.spot, aim = run.aim, thread = U.field(s, "command_thread") }
			st.cover_shots = st.cover_shots + 1
			return 0
		end
		return 1
	end
	-- Closer than keep_min starts a run; once running, they go on to the distance it was for.
	local danger = pd and pd < (run and not run.step and run.keep or range * cfg.keep_min // 100)
	if run and run.step and danger then run.step = nil end -- the bug turned on them: a real run now
	if run and run.step then
		-- Back-off step: done on arrival or once the weapon is ready.
		if ready or arrived then
			stop_run(s, run, pos, active, range, imp)
			return 0
		end
		return 1
	elseif run then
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
	elseif walking then
		st.bound[s] = nil
		return 0 -- on an order
	elseif not danger and take_cover(s, pos, active, range, imp, left, now) then
		return 1
	elseif left <= 0 then
		defend(s, pursuer, any_d, range, now)
		return 0 -- about to fire
	end
	-- Standing, just fired: enough reload left to run, or a fast weapon and
	-- they've stood shooting long enough. Not if there was no way out just now.
	local fast = SM.is_fast(s)
	if fast then
		if st.stood[s] then
			if now + left <= st.next_at[s] then return 0 end -- no shot since they stopped
			local near = in_reach or pd and pd < range * cfg.near_pct // 100
			if not near and now - st.stood[s] < cfg.stand_ms then return 0 end
		end
	elseif left < cfg.min_run_ms then
		return 0
	end
	if st.blocked[s] and now - st.blocked[s] < cfg.blocked_retry_ms then return 0 end
	local step
	if not danger then
		-- Any bug too close (after them or not): a few steps back.
		if nearest_active(pos, short) >= cfg.crowd_m * 1000 then return 0 end
		step = cfg.back_step_m * 1000
	end
	if not start_run(s, pos, active, range, imp, allies, step) then return 0 end
	if fast then
		st.run[s].until_at = now + cfg.fall_back_ms
		st.fall_backs = st.fall_backs + 1
	end
	if step then st.back_steps = st.back_steps + 1 else st.runs = st.runs + 1 end
	return 1
end

---------------------------------------------------------------- registration

-- True while the survivor is running (others shouldn't re-order them).
function SM.is_stepping(unit)
	return SM.state.run[unit] ~= nil
end

function SM.stats()
	return { steps_back = SM.state.runs, pinned = SM.state.forced, shots = SM.state.shots,
		covered_runs = SM.state.covered, back_steps = SM.state.back_steps, tower_trips = SM.state.tower_trips,
		fall_backs = SM.state.fall_backs, no_way = SM.state.no_way, defends = SM.state.defends,
		cover_trips = SM.state.cover_trips, cover_shots = SM.state.cover_shots }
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
